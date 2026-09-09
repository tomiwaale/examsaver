-- ============================================================
-- Migration 081: Competition integrity hardening
--
-- Closes the gaps that made a prize competition impossible to
-- run fairly:
--
--   1. The answer key (competition_questions.correct_option) was
--      readable by any authenticated user as soon as a
--      competition was published — hours or days before it
--      started. Questions are now served only through
--      start_competition_attempt(), which strips the key.
--   2. Scores were computed on the client and PATCHed straight
--      into competition_attempts. Grading now happens in the DB;
--      direct INSERT/UPDATE on attempts is revoked.
--   3. The quiz deadline was a client-side countdown only. The
--      grading RPCs assert the server clock is inside
--      started_at + duration_seconds and inside the competition
--      window, and a cron sweep auto-submits anything expired.
--   4. Submitted attempts (answers JSONB, with is_correct per
--      question) were world-readable the moment is_complete
--      flipped — the first finisher became the answer key for
--      everyone still writing. Full attempts are now owner + org
--      only; everyone else reads competition_leaderboard.
--   5. visibility = 'invite_only' was decorative: every
--      published competition was listed to every user and could
--      be joined without the code. Joining goes through
--      join_competition(), which checks the code.
--   6. eligibility_email_domain and max_participants were
--      enforced nowhere. Both are now checked on join.
--
-- Also: competition_summary / competition_leaderboard /
-- competition_participant_counts were plain views owned by
-- postgres, so client reads through them bypassed RLS on the
-- underlying tables entirely. competition_summary and
-- competition_participant_counts become security_invoker; the
-- leaderboard stays definer (it must read other people's
-- attempts) but only exposes safe columns and only for
-- competitions the caller can see.
--
-- User-facing errors are raised with SQLSTATE 'X0001'; the
-- Flutter client surfaces those messages verbatim and keeps
-- hiding everything else.
-- ============================================================

-- ─── 0. Schema additions ─────────────────────────────────────────────────────

-- Per-attempt option permutation, so the server can shuffle options and still
-- grade the displayed index the student actually tapped.
--   option_orders = { "<question_id>": [2,0,3,1], ... }
-- meaning displayed index i shows the question's original option at
-- option_orders[question_id][i].
ALTER TABLE public.competition_attempts
  ADD COLUMN IF NOT EXISTS option_orders JSONB NOT NULL DEFAULT '{}'::jsonb;

-- ─── 1. Helpers ──────────────────────────────────────────────────────────────

-- Displayed index -> original option index.
CREATE OR REPLACE FUNCTION public.competition_original_option(_perm JSONB, _displayed INTEGER)
RETURNS INTEGER
LANGUAGE SQL IMMUTABLE
AS $$
  SELECT CASE
           WHEN _perm IS NULL OR _displayed IS NULL THEN _displayed
           ELSE (_perm ->> _displayed)::INTEGER
         END;
$$;

-- Original option index -> displayed index.
CREATE OR REPLACE FUNCTION public.competition_displayed_option(_perm JSONB, _original INTEGER)
RETURNS INTEGER
LANGUAGE SQL IMMUTABLE
AS $$
  SELECT CASE
           WHEN _perm IS NULL THEN _original
           ELSE (
             SELECT (t.ord - 1)::INTEGER
             FROM jsonb_array_elements_text(_perm) WITH ORDINALITY AS t(val, ord)
             WHERE t.val::INTEGER = _original
             LIMIT 1
           )
         END;
$$;

-- Has the caller joined this competition?
CREATE OR REPLACE FUNCTION public.is_competition_participant(_competition_id UUID)
RETURNS BOOLEAN
LANGUAGE SQL STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.competition_participants
    WHERE competition_id = _competition_id AND user_id = auth.uid()
  );
$$;

-- Can the caller see that this competition exists at all?
--
-- Deliberately NOT can_view_competition(): migration 080 defines that name for
-- the organiser-side gate (service context / platform admin / org viewer) that
-- its analytics RPCs sit behind. This is the student-facing listing gate and is
-- true for far more people — the two must not be merged.
CREATE OR REPLACE FUNCTION public.can_browse_competition(_competition_id UUID)
RETURNS BOOLEAN
LANGUAGE SQL STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.competitions c
    WHERE c.id = _competition_id
      AND (
        public.is_platform_admin()
        OR public.has_org_role(c.org_id, 'viewer')
        OR (
          c.status IN ('published', 'live', 'ended')
          AND (
            c.visibility = 'public'
            OR public.is_competition_participant(c.id)
          )
        )
      )
  );
$$;

-- ─── 2. competitions: invite_only is no longer decorative ────────────────────

DROP POLICY IF EXISTS "comp_select" ON public.competitions;

CREATE POLICY "comp_select"
  ON public.competitions FOR SELECT
  USING (
    public.is_platform_admin()
    OR public.has_org_role(org_id, 'viewer')
    OR (
      status IN ('published', 'live', 'ended')
      AND (
        visibility = 'public'
        OR public.is_competition_participant(id)
      )
    )
  );

-- ─── 3. competition_questions: the answer key stops leaving the DB ───────────
-- Students never select this table directly any more; they get questions from
-- start_competition_attempt(), which omits correct_option and (until the
-- question is answered) explanation.

DROP POLICY IF EXISTS "comp_q_select" ON public.competition_questions;

CREATE POLICY "comp_q_select"
  ON public.competition_questions FOR SELECT
  USING (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND public.has_org_role(c.org_id, 'viewer')
    )
  );

-- ─── 4. competition_participants: joining goes through the RPC ───────────────

DROP POLICY IF EXISTS "participant_select"      ON public.competition_participants;
DROP POLICY IF EXISTS "participant_insert"      ON public.competition_participants;
DROP POLICY IF EXISTS "participant_delete_self" ON public.competition_participants;

CREATE POLICY "participant_select"
  ON public.competition_participants FOR SELECT
  USING (
    user_id = auth.uid()
    OR public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND public.has_org_role(c.org_id, 'viewer')
    )
  );

-- Leaving is only allowed before the attempt exists; after that the attempt row
-- is the record of participation and dropping out would orphan it.
CREATE POLICY "participant_delete_self"
  ON public.competition_participants FOR DELETE
  USING (
    user_id = auth.uid()
    AND NOT EXISTS (
      -- Qualified on both sides: competition_attempts has a competition_id of
      -- its own, so a bare name here would bind to the inner table.
      SELECT 1 FROM public.competition_attempts a
      WHERE a.competition_id = competition_participants.competition_id
        AND a.user_id = auth.uid()
    )
  );

REVOKE INSERT, UPDATE ON public.competition_participants FROM authenticated, anon;

-- ─── 5. competition_attempts: no client writes, no cross-reading ─────────────

DROP POLICY IF EXISTS "attempt_select"      ON public.competition_attempts;
DROP POLICY IF EXISTS "attempt_insert"      ON public.competition_attempts;
DROP POLICY IF EXISTS "attempt_update_self" ON public.competition_attempts;

-- Own attempt, org staff, platform admin. Nobody else — a finished attempt is
-- a full answer key for anyone still writing.
CREATE POLICY "attempt_select"
  ON public.competition_attempts FOR SELECT
  USING (
    user_id = auth.uid()
    OR public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND public.has_org_role(c.org_id, 'viewer')
    )
  );

-- All writes are through the SECURITY DEFINER RPCs below.
REVOKE INSERT, UPDATE, DELETE ON public.competition_attempts FROM authenticated, anon;

-- ─── 6. Views: stop bypassing RLS ────────────────────────────────────────────

-- These are owned by postgres, so without security_invoker a client reading
-- them sees every row regardless of the policies above.

-- competition_summary counted questions with a LEFT JOIN, which under
-- security_invoker would now count only the rows comp_q_select lets the caller
-- see — zero, for every student. The count comes from a definer helper instead,
-- so the number survives without the rows behind it being readable.
CREATE OR REPLACE FUNCTION public.competition_question_count(_competition_id UUID)
RETURNS INTEGER
LANGUAGE SQL STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COUNT(*)::INTEGER
  FROM public.competition_questions
  WHERE competition_id = _competition_id;
$$;

GRANT EXECUTE ON FUNCTION public.competition_question_count(UUID) TO authenticated;

-- Columns are listed out rather than SELECT c.* so that invite_code can be
-- withheld: a participant in an invite-only competition can read its row, and
-- with c.* they could lift the code out of a list response and hand entry to
-- anyone. A new column on competitions has to be added here deliberately.
DROP VIEW IF EXISTS public.competition_summary;

CREATE VIEW public.competition_summary
WITH (security_invoker = on) AS
SELECT
  c.id,
  c.org_id,
  c.title,
  c.description,
  c.banner_url,
  c.starts_at,
  c.ends_at,
  c.duration_seconds,
  c.visibility,
  CASE
    -- 080's is_service_context() answers the same question for the RPCs; the
    -- role is checked directly here because this view is also reachable by
    -- anon, which that function is deliberately not granted to.
    WHEN current_user IN ('postgres', 'service_role')   -- admin dashboard, backend
      OR c.visibility <> 'invite_only'
      OR public.is_platform_admin()
      OR public.has_org_role(c.org_id, 'viewer')
    THEN c.invite_code
  END AS invite_code,
  c.eligibility_email_domain,
  c.max_participants,
  c.randomize_questions,
  c.randomize_options,
  c.show_explanations,
  c.status,
  c.published_at,
  c.created_by,
  c.created_at,
  c.updated_at,
  public.competition_question_count(c.id) AS question_count
FROM public.competitions c;

GRANT SELECT ON public.competition_summary TO anon, authenticated, service_role;

-- Participant counts must stay readable for competitions you can see, which
-- means aggregating over rows participant_select would hide — so this one stays
-- a definer view, gated to visible competitions and exposing only the count.
CREATE OR REPLACE VIEW public.competition_participant_counts AS
SELECT t.competition_id, t.participant_count
FROM (
  SELECT competition_id, COUNT(*)::INTEGER AS participant_count
  FROM public.competition_participants
  GROUP BY competition_id
) t
WHERE public.can_browse_competition(t.competition_id);

-- Same reasoning for the leaderboard: it is the only cross-user read of
-- competition_attempts, and it exposes score + submitted_at, never answers.
CREATE OR REPLACE VIEW public.competition_leaderboard AS
SELECT
  a.competition_id,
  a.user_id,
  p.display_name,
  p.avatar_url,
  a.score,
  a.submitted_at,
  RANK() OVER (
    PARTITION BY a.competition_id
    ORDER BY a.score DESC, a.submitted_at ASC
  ) AS rank
FROM public.competition_attempts a
JOIN public.profiles p ON p.id = a.user_id
WHERE a.is_complete = TRUE
  AND public.can_browse_competition(a.competition_id);

-- ─── 7. Read RPCs ────────────────────────────────────────────────────────────

-- The shape competition_summary gives the app. invite_code is included only for
-- org staff — a participant who can read the code can hand out entry to a
-- competition that is invite-only precisely to stop that.
CREATE OR REPLACE FUNCTION public.competition_public_json(_c public.competitions)
RETURNS JSONB
LANGUAGE SQL STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT (to_jsonb(_c) - 'created_by' - 'invite_code')
    || jsonb_build_object(
         'question_count',  public.competition_question_count(_c.id),
         'participant_count',
           (SELECT COUNT(*)::INTEGER FROM public.competition_participants p
             WHERE p.competition_id = _c.id),
         'organizations',
           (SELECT jsonb_build_object('name', o.name, 'logo_url', o.logo_url)
              FROM public.organizations o WHERE o.id = _c.org_id)
       )
    || CASE
         WHEN public.is_platform_admin() OR public.has_org_role(_c.org_id, 'viewer')
           THEN jsonb_build_object('invite_code', _c.invite_code)
         ELSE '{}'::jsonb
       END;
$$;

-- One competition by id. An invite code stands in for visibility so a student
-- following an invite link can read the detail page before joining.
CREATE OR REPLACE FUNCTION public.get_competition(
  p_competition_id UUID,
  p_invite_code    TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_c public.competitions;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to view competitions.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_c FROM public.competitions WHERE id = p_competition_id;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  IF NOT public.can_browse_competition(v_c.id)
     AND NOT (
       p_invite_code IS NOT NULL
       AND v_c.invite_code IS NOT NULL
       AND upper(btrim(p_invite_code)) = upper(v_c.invite_code)
       AND v_c.status IN ('published', 'live', 'ended')
     )
  THEN
    RETURN NULL;
  END IF;

  RETURN public.competition_public_json(v_c);
END;
$$;

-- Invite-code lookup. competitions.invite_code is no longer selectable by
-- students, so the code screen resolves it here.
CREATE OR REPLACE FUNCTION public.get_competition_by_code(p_code TEXT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_c public.competitions;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to use an invite code.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_c
  FROM public.competitions
  WHERE invite_code IS NOT NULL
    AND upper(invite_code) = upper(btrim(p_code))
    AND status IN ('published', 'live', 'ended');

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  RETURN public.competition_public_json(v_c);
END;
$$;

-- ─── 8. Joining ──────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.join_competition(
  p_competition_id UUID,
  p_invite_code    TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid       UUID := auth.uid();
  v_c         public.competitions;
  v_is_staff  BOOLEAN;
  v_email     TEXT;
  v_confirmed TIMESTAMPTZ;
  v_taken     INTEGER;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to join a competition.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_c FROM public.competitions WHERE id = p_competition_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This competition no longer exists.' USING ERRCODE = 'X0001';
  END IF;

  -- Already in — idempotent, and re-joining must not re-check a seat cap the
  -- participant already holds.
  IF EXISTS (
    SELECT 1 FROM public.competition_participants
    WHERE competition_id = p_competition_id AND user_id = v_uid
  ) THEN
    RETURN jsonb_build_object('status', 'joined',
                              'competition', public.competition_public_json(v_c));
  END IF;

  v_is_staff := public.is_platform_admin() OR public.has_org_role(v_c.org_id, 'viewer');

  IF v_c.status NOT IN ('published', 'live') THEN
    RAISE EXCEPTION 'This competition is not open for entries.' USING ERRCODE = 'X0001';
  END IF;

  IF v_c.ends_at IS NOT NULL AND NOW() > v_c.ends_at THEN
    RAISE EXCEPTION 'This competition has already closed.' USING ERRCODE = 'X0001';
  END IF;

  -- invite_only
  IF v_c.visibility = 'invite_only' AND NOT v_is_staff THEN
    IF p_invite_code IS NULL
       OR v_c.invite_code IS NULL
       OR upper(btrim(p_invite_code)) <> upper(v_c.invite_code) THEN
      RAISE EXCEPTION 'This competition is invite-only. Enter the invite code to join.'
        USING ERRCODE = 'X0001';
    END IF;
  END IF;

  -- eligibility_email_domain
  IF NOT v_is_staff
     AND v_c.eligibility_email_domain IS NOT NULL
     AND btrim(v_c.eligibility_email_domain) <> '' THEN
    SELECT u.email, u.email_confirmed_at INTO v_email, v_confirmed
    FROM auth.users u WHERE u.id = v_uid;

    -- An unverified address would make the domain rule free to bypass.
    IF v_confirmed IS NULL THEN
      RAISE EXCEPTION 'Verify your email address before joining this competition.'
        USING ERRCODE = 'X0001';
    END IF;

    IF split_part(lower(COALESCE(v_email, '')), '@', 2)
       <> lower(btrim(v_c.eligibility_email_domain)) THEN
      RAISE EXCEPTION 'This competition is only open to @% email addresses.',
        lower(btrim(v_c.eligibility_email_domain)) USING ERRCODE = 'X0001';
    END IF;
  END IF;

  -- max_participants — serialised per competition so the cap can't be raced.
  IF v_c.max_participants IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('competition_join:' || p_competition_id::TEXT));
    SELECT COUNT(*) INTO v_taken
    FROM public.competition_participants WHERE competition_id = p_competition_id;
    IF v_taken >= v_c.max_participants THEN
      RAISE EXCEPTION 'This competition is full — all % seats have been taken.',
        v_c.max_participants USING ERRCODE = 'X0001';
    END IF;
  END IF;

  INSERT INTO public.competition_participants (competition_id, user_id)
  VALUES (p_competition_id, v_uid)
  ON CONFLICT (competition_id, user_id) DO NOTHING;

  RETURN jsonb_build_object('status', 'joined',
                            'competition', public.competition_public_json(v_c));
END;
$$;

-- ─── 9. Attempts: server-side grading and deadline ───────────────────────────

-- The moment this attempt must be in by: the student's own timer, capped by the
-- competition's window close.
CREATE OR REPLACE FUNCTION public.competition_attempt_deadline(
  _started_at TIMESTAMPTZ, _duration_seconds INTEGER, _ends_at TIMESTAMPTZ
)
RETURNS TIMESTAMPTZ
LANGUAGE SQL IMMUTABLE
AS $$
  SELECT LEAST(
    _started_at + make_interval(secs => _duration_seconds),
    COALESCE(_ends_at, 'infinity'::TIMESTAMPTZ)
  );
$$;

-- Regrade an attempt's answers from the questions themselves and close it.
-- Answers are only ever written by submit_competition_answer(), but regrading
-- on close means a row written by the old client (or by hand) still ends up
-- with the score the answer key says it earned.
CREATE OR REPLACE FUNCTION public.finalize_competition_attempt(
  _attempt_id   UUID,
  _submitted_at TIMESTAMPTZ DEFAULT NOW()
)
RETURNS public.competition_attempts
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_attempt public.competition_attempts;
BEGIN
  WITH src AS (
    SELECT id, competition_id, answers, option_orders
    FROM public.competition_attempts
    WHERE id = _attempt_id
    FOR UPDATE
  ),
  answer_rows AS (
    SELECT
      s.id,
      e.ord,
      jsonb_build_object(
        'question_id',     e.ans ->> 'question_id',
        'selected_option', (e.ans ->> 'selected_option')::INTEGER,
        'is_correct',
          CASE
            -- Attempts started before this migration have no server-side option
            -- permutation, so their stored index means whatever the old client
            -- shuffled it to. Regrading those would penalise honest students
            -- mid-competition; keep what was recorded. Every attempt started
            -- from here on has a permutation and is graded from the key.
            WHEN s.option_orders ? (e.ans ->> 'question_id') THEN
              COALESCE(
                public.competition_original_option(
                  s.option_orders -> (e.ans ->> 'question_id'),
                  (e.ans ->> 'selected_option')::INTEGER
                ) = q.correct_option, FALSE)
            ELSE COALESCE((e.ans ->> 'is_correct')::BOOLEAN, FALSE)
          END,
        'time_taken_ms',   COALESCE((e.ans ->> 'time_taken_ms')::INTEGER, 0)
      ) AS answer
    FROM src s
    JOIN LATERAL jsonb_array_elements(s.answers)
      WITH ORDINALITY AS e(ans, ord) ON TRUE
    LEFT JOIN public.competition_questions q
      ON q.id = (e.ans ->> 'question_id')::UUID
     AND q.competition_id = s.competition_id
  ),
  graded AS (
    SELECT
      s.id,
      COALESCE((SELECT jsonb_agg(r.answer ORDER BY r.ord)
                  FROM answer_rows r WHERE r.id = s.id), '[]'::jsonb) AS answers,
      COALESCE((SELECT COUNT(*) FROM answer_rows r
                 WHERE r.id = s.id AND (r.answer ->> 'is_correct')::BOOLEAN), 0)::INTEGER AS score
    FROM src s
  )
  UPDATE public.competition_attempts a
  SET answers      = g.answers,
      score        = g.score,
      is_complete  = TRUE,
      submitted_at = COALESCE(a.submitted_at, _submitted_at)
  FROM graded g
  WHERE a.id = g.id
  RETURNING a.* INTO v_attempt;

  RETURN v_attempt;
END;
$$;

-- Client-facing attempt payload. deadline_at and server_now let the app run its
-- countdown off the server clock instead of the device clock.
CREATE OR REPLACE FUNCTION public.competition_attempt_json(
  _a public.competition_attempts, _c public.competitions
)
RETURNS JSONB
LANGUAGE SQL STABLE
AS $$
  SELECT to_jsonb(_a) - 'option_orders'
    || jsonb_build_object(
         'deadline_at', public.competition_attempt_deadline(
                          _a.started_at, _c.duration_seconds, _c.ends_at),
         'server_now',  NOW()
       );
$$;

-- Start (or resume) an attempt. This is the only way a student gets the
-- questions, and the payload never carries correct_option — nor explanation for
-- a question they haven't answered yet, since explanations usually give the
-- answer away.
CREATE OR REPLACE FUNCTION public.start_competition_attempt(p_competition_id UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid       UUID := auth.uid();
  v_c         public.competitions;
  v_attempt   public.competition_attempts;
  v_order     JSONB;
  v_perms     JSONB;
  v_answered  JSONB;
  v_questions JSONB;
  v_email     TEXT;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to take a competition.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_c FROM public.competitions WHERE id = p_competition_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This competition no longer exists.' USING ERRCODE = 'X0001';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.competition_participants
    WHERE competition_id = p_competition_id AND user_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Join this competition before starting the quiz.' USING ERRCODE = 'X0001';
  END IF;

  -- A published competition with no start time only opens when an organiser
  -- flips it live; one with a start time opens at that time.
  IF NOT (
    v_c.status = 'live'
    OR (v_c.status = 'published' AND v_c.starts_at IS NOT NULL AND NOW() >= v_c.starts_at)
  ) THEN
    RAISE EXCEPTION 'This competition has not started yet.' USING ERRCODE = 'X0001';
  END IF;

  IF v_c.ends_at IS NOT NULL AND NOW() > v_c.ends_at THEN
    RAISE EXCEPTION 'This competition has closed.' USING ERRCODE = 'X0001';
  END IF;

  -- Re-check eligibility here too: the rule may have been set after the
  -- participant row was created.
  IF v_c.eligibility_email_domain IS NOT NULL
     AND btrim(v_c.eligibility_email_domain) <> ''
     AND NOT (public.is_platform_admin() OR public.has_org_role(v_c.org_id, 'viewer')) THEN
    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_uid;
    IF split_part(lower(COALESCE(v_email, '')), '@', 2)
       <> lower(btrim(v_c.eligibility_email_domain)) THEN
      RAISE EXCEPTION 'This competition is only open to @% email addresses.',
        lower(btrim(v_c.eligibility_email_domain)) USING ERRCODE = 'X0001';
    END IF;
  END IF;

  SELECT * INTO v_attempt
  FROM public.competition_attempts
  WHERE competition_id = p_competition_id AND user_id = v_uid;

  IF NOT FOUND THEN
    -- Question order: shuffled once, here, and persisted — so a resume shows
    -- the same paper, and the client has no say in it.
    SELECT COALESCE(jsonb_agg(t.id ORDER BY t.sort_key, t.display_order, t.id), '[]'::jsonb)
      INTO v_order
    FROM (
      SELECT q.id, q.display_order,
             CASE WHEN v_c.randomize_questions THEN random() ELSE 0 END AS sort_key
      FROM public.competition_questions q
      WHERE q.competition_id = p_competition_id
    ) t;

    IF v_order = '[]'::jsonb THEN
      RAISE EXCEPTION 'This competition has no questions yet.' USING ERRCODE = 'X0001';
    END IF;

    -- Option permutation per question: displayed index -> original index.
    SELECT COALESCE(jsonb_object_agg(q.id::TEXT, p.perm), '{}'::jsonb)
      INTO v_perms
    FROM public.competition_questions q
    CROSS JOIN LATERAL (
      SELECT COALESCE(jsonb_agg(s.ord ORDER BY s.rnd), '[]'::jsonb) AS perm
      FROM (
        SELECT g.i - 1 AS ord,
               CASE WHEN v_c.randomize_options THEN random() ELSE g.i::DOUBLE PRECISION END AS rnd
        FROM generate_series(1, jsonb_array_length(q.options)) AS g(i)
      ) s
    ) p
    WHERE q.competition_id = p_competition_id;

    INSERT INTO public.competition_attempts
      (competition_id, user_id, question_order, option_orders, answers, score, is_complete)
    VALUES
      (p_competition_id, v_uid, v_order, v_perms, '[]'::jsonb, 0, FALSE)
    ON CONFLICT (competition_id, user_id) DO NOTHING
    RETURNING * INTO v_attempt;

    -- Lost the race with another device: take the attempt that won.
    IF v_attempt.id IS NULL THEN
      SELECT * INTO v_attempt
      FROM public.competition_attempts
      WHERE competition_id = p_competition_id AND user_id = v_uid;
    END IF;
  END IF;

  -- Resumed past the deadline: close it out rather than handing back a paper
  -- that can no longer be answered.
  IF NOT v_attempt.is_complete
     AND NOW() > public.competition_attempt_deadline(
                   v_attempt.started_at, v_c.duration_seconds, v_c.ends_at) THEN
    v_attempt := public.finalize_competition_attempt(v_attempt.id);
  END IF;

  -- Which questions this student has already answered — those may carry their
  -- key back, since the answer is locked in.
  SELECT COALESCE(jsonb_object_agg(e.ans ->> 'question_id', TRUE), '{}'::jsonb)
    INTO v_answered
  FROM jsonb_array_elements(v_attempt.answers) AS e(ans);

  SELECT COALESCE(jsonb_agg(payload ORDER BY qo.ord), '[]'::jsonb)
    INTO v_questions
  FROM jsonb_array_elements_text(v_attempt.question_order) WITH ORDINALITY AS qo(qid, ord)
  JOIN public.competition_questions q ON q.id = qo.qid::UUID
  CROSS JOIN LATERAL (
    SELECT jsonb_build_object(
             'id',             q.id,
             'competition_id', q.competition_id,
             'question_text',  q.question_text,
             'options', (
               SELECT COALESCE(jsonb_agg(q.options -> t.val::INTEGER ORDER BY t.ord), q.options)
               FROM jsonb_array_elements_text(
                      v_attempt.option_orders -> q.id::TEXT
                    ) WITH ORDINALITY AS t(val, ord)
             ),
             'topic',          q.topic,
             'difficulty',     q.difficulty,
             'display_order',  qo.ord - 1
           )
           || CASE
                WHEN v_attempt.is_complete OR (v_answered ? q.id::TEXT)
                  THEN jsonb_build_object(
                         'correct_option', public.competition_displayed_option(
                                             v_attempt.option_orders -> q.id::TEXT,
                                             q.correct_option),
                         'explanation',    CASE WHEN v_c.show_explanations
                                                THEN q.explanation END)
                ELSE '{}'::jsonb
              END AS payload
  ) built;

  RETURN jsonb_build_object(
    'attempt',   public.competition_attempt_json(v_attempt, v_c),
    'questions', v_questions
  );
END;
$$;

-- Grade one answer. The client sends the index it displayed; the server maps it
-- back through the attempt's own permutation and compares against the key.
CREATE OR REPLACE FUNCTION public.submit_competition_answer(
  p_attempt_id      UUID,
  p_question_id     UUID,
  p_selected_option INTEGER,
  p_time_taken_ms   INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid        UUID := auth.uid();
  v_attempt    public.competition_attempts;
  v_c          public.competitions;
  v_q          public.competition_questions;
  v_perm       JSONB;
  v_original   INTEGER;
  v_correct    BOOLEAN;
  v_answers    JSONB;
  v_score      INTEGER;
  v_existing   JSONB;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to answer.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_attempt
  FROM public.competition_attempts WHERE id = p_attempt_id FOR UPDATE;

  IF NOT FOUND OR v_attempt.user_id <> v_uid THEN
    RAISE EXCEPTION 'That attempt is not yours.' USING ERRCODE = 'X0001';
  END IF;

  IF v_attempt.is_complete THEN
    RAISE EXCEPTION 'This attempt has already been submitted.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_c FROM public.competitions WHERE id = v_attempt.competition_id;

  -- Server-side deadline. Backgrounding the app and coming back tomorrow gets
  -- the attempt closed at the score it had, not a late answer. An organiser
  -- ending the competition early does the same thing.
  IF v_c.status IN ('ended', 'cancelled')
     OR NOW() > public.competition_attempt_deadline(
                  v_attempt.started_at, v_c.duration_seconds, v_c.ends_at) THEN
    v_attempt := public.finalize_competition_attempt(v_attempt.id);
    RETURN jsonb_build_object(
      'status',  'expired',
      'attempt', public.competition_attempt_json(v_attempt, v_c)
    );
  END IF;

  SELECT * INTO v_q
  FROM public.competition_questions
  WHERE id = p_question_id AND competition_id = v_attempt.competition_id;

  IF NOT FOUND OR NOT (v_attempt.question_order ? p_question_id::TEXT) THEN
    RAISE EXCEPTION 'That question is not part of this attempt.' USING ERRCODE = 'X0001';
  END IF;

  -- Answers are final: replaying the same question returns what was recorded
  -- rather than letting a second guess overwrite the first.
  SELECT e.ans INTO v_existing
  FROM jsonb_array_elements(v_attempt.answers) AS e(ans)
  WHERE e.ans ->> 'question_id' = p_question_id::TEXT
  LIMIT 1;

  v_perm := v_attempt.option_orders -> p_question_id::TEXT;

  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object(
      'status',          'already_answered',
      'is_correct',      (v_existing ->> 'is_correct')::BOOLEAN,
      'selected_option', (v_existing ->> 'selected_option')::INTEGER,
      'correct_option',  public.competition_displayed_option(v_perm, v_q.correct_option),
      'explanation',     CASE WHEN v_c.show_explanations THEN v_q.explanation END,
      'score',           v_attempt.score
    );
  END IF;

  IF p_selected_option IS NULL
     OR p_selected_option < 0
     OR p_selected_option >= jsonb_array_length(v_q.options) THEN
    RAISE EXCEPTION 'That is not one of the options.' USING ERRCODE = 'X0001';
  END IF;

  v_original := public.competition_original_option(v_perm, p_selected_option);
  v_correct  := v_original = v_q.correct_option;

  v_answers := v_attempt.answers || jsonb_build_array(jsonb_build_object(
    'question_id',     p_question_id,
    'selected_option', p_selected_option,
    'is_correct',      v_correct,
    'time_taken_ms',   GREATEST(COALESCE(p_time_taken_ms, 0), 0)
  ));

  SELECT COUNT(*)::INTEGER INTO v_score
  FROM jsonb_array_elements(v_answers) AS e(ans)
  WHERE (e.ans ->> 'is_correct')::BOOLEAN;

  UPDATE public.competition_attempts
  SET answers = v_answers, score = v_score
  WHERE id = v_attempt.id;

  RETURN jsonb_build_object(
    'status',          'ok',
    'is_correct',      v_correct,
    'selected_option', p_selected_option,
    'correct_option',  public.competition_displayed_option(v_perm, v_q.correct_option),
    'explanation',     CASE WHEN v_c.show_explanations THEN v_q.explanation END,
    'score',           v_score
  );
END;
$$;

-- Final submit. Score comes out of finalize_competition_attempt(), never off
-- the wire.
CREATE OR REPLACE FUNCTION public.submit_competition_attempt(p_attempt_id UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid     UUID := auth.uid();
  v_attempt public.competition_attempts;
  v_c       public.competitions;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to submit.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_attempt
  FROM public.competition_attempts WHERE id = p_attempt_id FOR UPDATE;

  IF NOT FOUND OR v_attempt.user_id <> v_uid THEN
    RAISE EXCEPTION 'That attempt is not yours.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_c FROM public.competitions WHERE id = v_attempt.competition_id;

  IF NOT v_attempt.is_complete THEN
    v_attempt := public.finalize_competition_attempt(
      v_attempt.id,
      LEAST(NOW(), public.competition_attempt_deadline(
                     v_attempt.started_at, v_c.duration_seconds, v_c.ends_at))
    );
  END IF;

  RETURN jsonb_build_object(
    'status',  'submitted',
    'attempt', public.competition_attempt_json(v_attempt, v_c)
  );
END;
$$;

-- ─── 10. Sweep: close out attempts and competitions nobody submitted ─────────

CREATE OR REPLACE FUNCTION public.expire_competition_attempts()
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row   RECORD;
  v_count INTEGER := 0;
BEGIN
  FOR v_row IN
    SELECT a.id,
           public.competition_attempt_deadline(
             a.started_at, c.duration_seconds, c.ends_at) AS deadline
    FROM public.competition_attempts a
    JOIN public.competitions c ON c.id = a.competition_id
    WHERE a.is_complete = FALSE
      AND NOW() > public.competition_attempt_deadline(
                    a.started_at, c.duration_seconds, c.ends_at)
  LOOP
    PERFORM public.finalize_competition_attempt(v_row.id, v_row.deadline);
    v_count := v_count + 1;
  END LOOP;

  -- A competition whose window has closed shouldn't sit at 'live' forever.
  UPDATE public.competitions
  SET status = 'ended'
  WHERE status IN ('published', 'live')
    AND ends_at IS NOT NULL
    AND NOW() > ends_at;

  RETURN v_count;
END;
$$;

-- The sweep runs every minute and only ever looks at open attempts.
CREATE INDEX IF NOT EXISTS idx_comp_attempts_open
  ON public.competition_attempts (started_at)
  WHERE is_complete = FALSE;

CREATE EXTENSION IF NOT EXISTS pg_cron;

SELECT cron.unschedule('auto-submit-expired-competition-attempts')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'auto-submit-expired-competition-attempts'
);

SELECT cron.schedule(
  'auto-submit-expired-competition-attempts',
  '* * * * *',
  $$ SELECT public.expire_competition_attempts(); $$
);

-- ─── 11. Grants ──────────────────────────────────────────────────────────────

-- Internal: only the RPCs and the cron sweep may close an attempt.
REVOKE ALL ON FUNCTION public.finalize_competition_attempt(UUID, TIMESTAMPTZ) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.expire_competition_attempts()                   FROM PUBLIC;

REVOKE ALL ON FUNCTION public.get_competition(UUID, TEXT)                          FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_competition_by_code(TEXT)                        FROM PUBLIC;
REVOKE ALL ON FUNCTION public.join_competition(UUID, TEXT)                         FROM PUBLIC;
REVOKE ALL ON FUNCTION public.start_competition_attempt(UUID)                      FROM PUBLIC;
REVOKE ALL ON FUNCTION public.submit_competition_answer(UUID, UUID, INTEGER, INTEGER) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.submit_competition_attempt(UUID)                     FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.get_competition(UUID, TEXT)                          TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_competition_by_code(TEXT)                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.join_competition(UUID, TEXT)                         TO authenticated;
GRANT EXECUTE ON FUNCTION public.start_competition_attempt(UUID)                      TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_competition_answer(UUID, UUID, INTEGER, INTEGER) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_competition_attempt(UUID)                     TO authenticated;

-- Helpers used inside RLS policies and views are evaluated as the caller.
GRANT EXECUTE ON FUNCTION public.is_competition_participant(UUID)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_browse_competition(UUID)                TO authenticated;
GRANT EXECUTE ON FUNCTION public.competition_original_option(JSONB, INTEGER)  TO authenticated;
GRANT EXECUTE ON FUNCTION public.competition_displayed_option(JSONB, INTEGER) TO authenticated;
