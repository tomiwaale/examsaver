-- ============================================================
-- Migration 087: Per-question timers
--
-- An organisation can now set seconds_per_question. The whole
-- quiz duration stops being a number someone guesses and becomes
-- questions x seconds, kept in sync automatically.
--
-- The hard part is enforcing it without trusting the client.
-- Until now the server had exactly one timestamp it trusted:
-- started_at, forced to NOW() by trigger 042. time_taken_ms is
-- client-reported and taken at face value, so a per-question
-- deadline built on it would be advisory at best — a modified
-- client reports three seconds every time and never runs out.
--
-- No new round trip is needed to fix that. Answers are final
-- (081) and the client advances one question at a time, so the
-- moment a student moved on is exactly the moment their previous
-- answer reached the server. Stamping answered_at server-side
-- gives a trustworthy per-question clock for free:
--
--     deadline = last answer's answered_at (or started_at for
--                the first question)
--              + seconds_per_question
--              + a small grace
--     capped by the attempt deadline as before.
--
-- Running past it does NOT reject the answer — it records the
-- question as timed out, no credit, and starts a fresh window on
-- the next one. That matters: a student whose phone drops for
-- forty seconds loses the question they were on, not every
-- question after it. There is no way to gain time this way, only
-- to lose a question, so it stays safe to be forgiving.
--
-- Unanswered questions are deliberately NOT backfilled as
-- timeouts on finalise. A timeout is recorded only when the
-- student was actually sitting on that question, which keeps
-- "ran out of time here" distinguishable from "never got this
-- far" — the distinction the whole report turns on.
-- ============================================================

-- ─── 1. Schema ───────────────────────────────────────────────────────────────

ALTER TABLE public.competitions
  ADD COLUMN IF NOT EXISTS seconds_per_question INTEGER
    CHECK (seconds_per_question IS NULL OR seconds_per_question BETWEEN 5 AND 600);

COMMENT ON COLUMN public.competitions.seconds_per_question IS
  'When set, each question carries its own countdown and duration_seconds is '
  'derived as question_count * this value. NULL keeps the single whole-quiz '
  'budget.';

-- A per-question timer makes short papers normal — ten questions at fifteen
-- seconds is 150s, which the original floor of 300 rejected outright.
DO $$
DECLARE
  v_name TEXT;
BEGIN
  SELECT con.conname INTO v_name
  FROM pg_constraint con
  JOIN pg_class rel     ON rel.oid = con.conrelid
  JOIN pg_namespace nsp ON nsp.oid = rel.relnamespace
  WHERE nsp.nspname = 'public'
    AND rel.relname = 'competitions'
    AND con.contype = 'c'
    AND pg_get_constraintdef(con.oid) ILIKE '%duration_seconds%';

  IF v_name IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.competitions DROP CONSTRAINT %I', v_name);
  END IF;
END $$;

ALTER TABLE public.competitions
  ADD CONSTRAINT competitions_duration_seconds_check
  CHECK (duration_seconds BETWEEN 30 AND 14400);

-- ─── 2. Keep the total honest ────────────────────────────────────────────────
-- duration_seconds stays the one authority on the overall deadline — every
-- existing check, the cron sweep and the whole admin UI already read it. When
-- seconds_per_question is set it is derived rather than typed, so the two can
-- never disagree.

CREATE OR REPLACE FUNCTION public.competition_derived_duration(
  _seconds_per_question INTEGER,
  _question_count       INTEGER
)
RETURNS INTEGER
LANGUAGE SQL IMMUTABLE
AS $$
  SELECT LEAST(14400, GREATEST(30, _seconds_per_question * _question_count));
$$;

CREATE OR REPLACE FUNCTION public.sync_competition_duration()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INTEGER;
BEGIN
  IF NEW.seconds_per_question IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT COUNT(*)::INTEGER INTO v_count
  FROM public.competition_questions WHERE competition_id = NEW.id;

  -- A competition with no questions yet keeps whatever duration it has; the
  -- questions trigger below fixes it the moment the first one is added.
  IF v_count > 0 THEN
    NEW.duration_seconds :=
      public.competition_derived_duration(NEW.seconds_per_question, v_count);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS competitions_sync_duration ON public.competitions;
CREATE TRIGGER competitions_sync_duration
  BEFORE INSERT OR UPDATE OF seconds_per_question ON public.competitions
  FOR EACH ROW EXECUTE FUNCTION public.sync_competition_duration();

CREATE OR REPLACE FUNCTION public.resync_competition_duration_from_questions()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_comp  UUID := COALESCE(NEW.competition_id, OLD.competition_id);
  v_spq   INTEGER;
  v_count INTEGER;
BEGIN
  SELECT seconds_per_question INTO v_spq
  FROM public.competitions WHERE id = v_comp;

  IF v_spq IS NULL THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT COUNT(*)::INTEGER INTO v_count
  FROM public.competition_questions WHERE competition_id = v_comp;

  IF v_count > 0 THEN
    -- Only touches duration_seconds, so it never trips the status-announcement
    -- trigger and cannot recurse into competitions_sync_duration.
    UPDATE public.competitions
    SET duration_seconds = public.competition_derived_duration(v_spq, v_count)
    WHERE id = v_comp;
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS competition_questions_sync_duration ON public.competition_questions;
CREATE TRIGGER competition_questions_sync_duration
  AFTER INSERT OR DELETE ON public.competition_questions
  FOR EACH ROW EXECUTE FUNCTION public.resync_competition_duration_from_questions();

-- ─── 3. The per-question clock ───────────────────────────────────────────────

-- The client reveals the result for ~600ms before advancing, and then has to
-- get the next answer back over a mobile network. Charging a student for that
-- would make a tight timer unwinnable, so a couple of seconds are handed back.
CREATE OR REPLACE FUNCTION public.competition_answer_grace_seconds()
RETURNS INTEGER
LANGUAGE SQL IMMUTABLE
AS $$ SELECT 2; $$;

-- When this student last moved on. Legacy answers carry no answered_at and are
-- ignored, so a pre-084 attempt simply falls back to started_at.
CREATE OR REPLACE FUNCTION public.competition_last_answer_at(
  _a public.competition_attempts
)
RETURNS TIMESTAMPTZ
LANGUAGE SQL STABLE
AS $$
  SELECT COALESCE(
    (SELECT MAX((e.ans ->> 'answered_at')::TIMESTAMPTZ)
       FROM jsonb_array_elements(COALESCE(_a.answers, '[]'::jsonb)) AS e(ans)
      WHERE (e.ans ->> 'answered_at') IS NOT NULL),
    _a.started_at
  );
$$;

-- NULL when the competition has no per-question timer — every caller treats
-- that as "only the overall deadline applies".
CREATE OR REPLACE FUNCTION public.competition_question_deadline(
  _a public.competition_attempts,
  _c public.competitions
)
RETURNS TIMESTAMPTZ
LANGUAGE SQL STABLE
AS $$
  SELECT CASE
    WHEN _c.seconds_per_question IS NULL THEN NULL
    ELSE LEAST(
      public.competition_last_answer_at(_a)
        + make_interval(secs => _c.seconds_per_question
                              + public.competition_answer_grace_seconds()),
      public.competition_attempt_deadline(_a.started_at, _c.duration_seconds, _c.ends_at)
    )
  END;
$$;

GRANT EXECUTE ON FUNCTION public.competition_answer_grace_seconds()                    TO authenticated;
GRANT EXECUTE ON FUNCTION public.competition_last_answer_at(public.competition_attempts) TO authenticated;
GRANT EXECUTE ON FUNCTION public.competition_question_deadline(
  public.competition_attempts, public.competitions)                                     TO authenticated;

-- ─── 4. Attempt payload carries the question clock ───────────────────────────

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
         'server_now',  NOW(),
         -- NULL for a whole-quiz competition; the app shows one countdown or
         -- two depending on which of these is set.
         'seconds_per_question',  _c.seconds_per_question,
         'question_deadline_at',  public.competition_question_deadline(_a, _c)
       );
$$;

-- ─── 5. Grading, with the per-question deadline enforced ─────────────────────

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
  v_q_deadline TIMESTAMPTZ;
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

  -- Whole-attempt deadline first: past it, nothing more can be recorded.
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

  SELECT e.ans INTO v_existing
  FROM jsonb_array_elements(v_attempt.answers) AS e(ans)
  WHERE e.ans ->> 'question_id' = p_question_id::TEXT
  LIMIT 1;

  v_perm := v_attempt.option_orders -> p_question_id::TEXT;

  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object(
      'status',          'already_answered',
      'is_correct',      COALESCE((v_existing ->> 'is_correct')::BOOLEAN, FALSE),
      'timed_out',       COALESCE((v_existing ->> 'timed_out')::BOOLEAN, FALSE),
      'selected_option', (v_existing ->> 'selected_option')::INTEGER,
      'correct_option',  public.competition_displayed_option(v_perm, v_q.correct_option),
      'explanation',     CASE WHEN v_c.show_explanations THEN v_q.explanation END,
      'score',           v_attempt.score,
      'question_deadline_at', public.competition_question_deadline(v_attempt, v_c)
    );
  END IF;

  -- Per-question deadline. Recorded as a timeout rather than refused, so the
  -- next question starts from a clean NOW() and one dropped connection can't
  -- cascade into losing the rest of the paper.
  v_q_deadline := public.competition_question_deadline(v_attempt, v_c);

  IF v_q_deadline IS NOT NULL AND NOW() > v_q_deadline THEN
    v_answers := v_attempt.answers || jsonb_build_array(jsonb_build_object(
      'question_id',     p_question_id,
      'selected_option', NULL,
      'is_correct',      FALSE,
      'timed_out',       TRUE,
      'time_taken_ms',   0,
      'answered_at',     NOW()
    ));

    UPDATE public.competition_attempts
    SET answers = v_answers
    WHERE id = v_attempt.id
    RETURNING * INTO v_attempt;

    RETURN jsonb_build_object(
      'status',          'question_timed_out',
      'is_correct',      FALSE,
      'timed_out',       TRUE,
      'selected_option', NULL,
      'correct_option',  public.competition_displayed_option(v_perm, v_q.correct_option),
      'explanation',     CASE WHEN v_c.show_explanations THEN v_q.explanation END,
      'score',           v_attempt.score,
      'question_deadline_at', public.competition_question_deadline(v_attempt, v_c)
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
    'timed_out',       FALSE,
    'time_taken_ms',   GREATEST(COALESCE(p_time_taken_ms, 0), 0),
    -- Server clock, and the anchor the next question's countdown runs from.
    'answered_at',     NOW()
  ));

  SELECT COUNT(*)::INTEGER INTO v_score
  FROM jsonb_array_elements(v_answers) AS e(ans)
  WHERE (e.ans ->> 'is_correct')::BOOLEAN;

  UPDATE public.competition_attempts
  SET answers = v_answers, score = v_score
  WHERE id = v_attempt.id
  RETURNING * INTO v_attempt;

  RETURN jsonb_build_object(
    'status',          'ok',
    'is_correct',      v_correct,
    'timed_out',       FALSE,
    'selected_option', p_selected_option,
    'correct_option',  public.competition_displayed_option(v_perm, v_q.correct_option),
    'explanation',     CASE WHEN v_c.show_explanations THEN v_q.explanation END,
    'score',           v_score,
    'question_deadline_at', public.competition_question_deadline(v_attempt, v_c)
  );
END;
$$;

-- ─── 6. Letting the countdown reach zero ─────────────────────────────────────
-- Called by the app when the on-screen timer runs out. The server re-checks the
-- deadline rather than taking the client's word, so this can only ever forfeit
-- a question the student really did run out of time on.

CREATE OR REPLACE FUNCTION public.submit_competition_timeout(
  p_attempt_id  UUID,
  p_question_id UUID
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
  v_q_deadline TIMESTAMPTZ;
  v_answers    JSONB;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'You must be signed in.' USING ERRCODE = 'X0001';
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

  -- Already recorded, by an answer or an earlier timeout: hand back what stands.
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_attempt.answers) AS e(ans)
    WHERE e.ans ->> 'question_id' = p_question_id::TEXT
  ) THEN
    RETURN jsonb_build_object(
      'status',               'already_answered',
      'score',                v_attempt.score,
      'question_deadline_at', public.competition_question_deadline(v_attempt, v_c)
    );
  END IF;

  v_q_deadline := public.competition_question_deadline(v_attempt, v_c);

  IF v_q_deadline IS NULL THEN
    RAISE EXCEPTION 'This competition does not use per-question timing.'
      USING ERRCODE = 'X0001';
  END IF;

  -- A client whose clock is fast would otherwise be able to skip a question it
  -- still has time on. Refuse and let it keep counting.
  IF NOW() <= v_q_deadline THEN
    RETURN jsonb_build_object(
      'status',               'still_open',
      'score',                v_attempt.score,
      'question_deadline_at', v_q_deadline
    );
  END IF;

  v_answers := v_attempt.answers || jsonb_build_array(jsonb_build_object(
    'question_id',     p_question_id,
    'selected_option', NULL,
    'is_correct',      FALSE,
    'timed_out',       TRUE,
    'time_taken_ms',   0,
    'answered_at',     NOW()
  ));

  UPDATE public.competition_attempts
  SET answers = v_answers
  WHERE id = v_attempt.id
  RETURNING * INTO v_attempt;

  RETURN jsonb_build_object(
    'status',               'timed_out',
    'correct_option',       public.competition_displayed_option(
                              v_attempt.option_orders -> p_question_id::TEXT,
                              v_q.correct_option),
    'explanation',          CASE WHEN v_c.show_explanations THEN v_q.explanation END,
    'score',                v_attempt.score,
    'question_deadline_at', public.competition_question_deadline(v_attempt, v_c)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_competition_timeout(UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_competition_timeout(UUID, UUID) TO authenticated;

-- ─── 7. Finalising keeps the new fields ──────────────────────────────────────
-- The regrade rebuilds each answer object from scratch, so timed_out and
-- answered_at have to be carried across or a submitted attempt would forget
-- which questions ran out of time.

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
            -- A question that ran out of time is never correct, whatever else
            -- the row says.
            WHEN (e.ans ->> 'timed_out') = 'true' THEN FALSE
            -- Attempts started before 081 have no server-side option
            -- permutation, so their stored index means whatever the old client
            -- shuffled it to. Regrading those would penalise honest students;
            -- keep what was recorded.
            WHEN s.option_orders ? (e.ans ->> 'question_id') THEN
              COALESCE(
                public.competition_original_option(
                  s.option_orders -> (e.ans ->> 'question_id'),
                  (e.ans ->> 'selected_option')::INTEGER
                ) = q.correct_option, FALSE)
            ELSE COALESCE((e.ans ->> 'is_correct')::BOOLEAN, FALSE)
          END,
        'timed_out',       COALESCE((e.ans ->> 'timed_out') = 'true', FALSE),
        'time_taken_ms',   COALESCE((e.ans ->> 'time_taken_ms')::INTEGER, 0),
        'answered_at',     e.ans ->> 'answered_at'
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

-- ─── 8. Analytics: a timeout is not an answer ────────────────────────────────
-- Both functions gain a timed_out_count and stop counting forfeited questions
-- as responses, so "40% got this right" stays a share of the students who
-- actually answered it. The return signature changes, so these are dropped and
-- rebuilt rather than replaced.

DROP FUNCTION IF EXISTS public.get_competition_results(UUID);

CREATE FUNCTION public.get_competition_results(_comp_id UUID)
RETURNS TABLE (
  user_id          UUID,
  roster_id        UUID,
  display_name     TEXT,
  email            TEXT,
  external_id      TEXT,
  joined_at        TIMESTAMPTZ,
  started_at       TIMESTAMPTZ,
  submitted_at     TIMESTAMPTZ,
  duration_seconds INTEGER,
  answered_count   INTEGER,
  timed_out_count  INTEGER,
  correct_count    INTEGER,
  total_questions  INTEGER,
  percent          NUMERIC,
  progress_percent NUMERIC,
  status           TEXT,
  rank             INTEGER
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_total INTEGER;
BEGIN
  IF NOT public.can_view_competition(_comp_id) THEN
    RAISE EXCEPTION 'Not authorised to view this competition';
  END IF;

  SELECT COUNT(*)::INTEGER INTO v_total
  FROM public.competition_questions q WHERE q.competition_id = _comp_id;

  RETURN QUERY
  WITH people AS (
    SELECT p.user_id, p.joined_at
    FROM public.competition_participants p
    WHERE p.competition_id = _comp_id
    UNION
    SELECT a.user_id, NULL::TIMESTAMPTZ
    FROM public.competition_attempts a
    WHERE a.competition_id = _comp_id
      AND NOT EXISTS (
        SELECT 1 FROM public.competition_participants p2
        WHERE p2.competition_id = _comp_id AND p2.user_id = a.user_id
      )
  ),
  roster AS (
    SELECT r.id AS roster_id, r.email, r.full_name, r.external_id,
           COALESCE(r.user_id, pr.id) AS user_id
    FROM public.competition_roster r
    LEFT JOIN public.profiles pr ON lower(pr.email) = r.email
    WHERE r.competition_id = _comp_id
  ),
  merged AS (
    SELECT
      COALESCE(pe.user_id, ro.user_id) AS person_id,
      ro.roster_id,
      ro.email                         AS roster_email,
      ro.full_name                     AS roster_name,
      ro.external_id,
      pe.joined_at,
      (pe.user_id IS NOT NULL)         AS did_join
    FROM people pe
    FULL OUTER JOIN roster ro ON ro.user_id = pe.user_id
  ),
  scored AS (
    SELECT
      a.id, a.user_id, a.started_at, a.submitted_at, a.is_complete,
      COALESCE(t.answered, 0)  AS answered,
      COALESCE(t.timed_out, 0) AS timed_out,
      COALESCE(t.correct, 0)   AS correct
    FROM public.competition_attempts a
    LEFT JOIN LATERAL (
      SELECT
        COUNT(*) FILTER (WHERE (ans ->> 'timed_out') IS DISTINCT FROM 'true')::INTEGER AS answered,
        COUNT(*) FILTER (WHERE (ans ->> 'timed_out') = 'true')::INTEGER                AS timed_out,
        COUNT(*) FILTER (
          WHERE (ans ->> 'timed_out') IS DISTINCT FROM 'true'
            AND CASE
                  WHEN a.option_orders ? (ans ->> 'question_id')
                    THEN public.competition_original_option(
                           a.option_orders -> (ans ->> 'question_id'),
                           CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                                THEN (ans ->> 'selected_option')::INTEGER END
                         ) = cq.correct_option
                  -- Pre-081: the permutation was never persisted, so the
                  -- recorded verdict is all there is (see 083).
                  ELSE (ans ->> 'is_correct') = 'true'
                END
        )::INTEGER AS correct
      FROM jsonb_array_elements(COALESCE(a.answers, '[]'::jsonb)) ans
      JOIN public.competition_questions cq
        ON cq.competition_id = _comp_id
       AND cq.id::TEXT = (ans ->> 'question_id')
    ) t ON TRUE
    WHERE a.competition_id = _comp_id
  ),
  ranked AS (
    SELECT s.user_id,
           RANK() OVER (ORDER BY s.correct DESC, s.submitted_at ASC)::INTEGER AS rank
    FROM scored s
    WHERE s.is_complete
  )
  SELECT
    m.person_id,
    m.roster_id,
    COALESCE(NULLIF(btrim(COALESCE(pr.display_name, '')), ''), m.roster_name)          AS display_name,
    COALESCE(m.roster_email, lower(pr.email))                                          AS email,
    m.external_id,
    m.joined_at,
    s.started_at,
    s.submitted_at,
    CASE WHEN s.submitted_at IS NOT NULL
         THEN GREATEST(0, EXTRACT(EPOCH FROM (s.submitted_at - s.started_at))::INTEGER)
    END                                                                                AS duration_seconds,
    COALESCE(s.answered, 0)                                                            AS answered_count,
    COALESCE(s.timed_out, 0)                                                           AS timed_out_count,
    COALESCE(s.correct, 0)                                                             AS correct_count,
    v_total                                                                            AS total_questions,
    CASE WHEN s.id IS NULL OR v_total = 0 THEN NULL
         ELSE ROUND(s.correct::NUMERIC * 100 / v_total, 1) END                         AS percent,
    -- How far through the paper they are: a forfeited question is still a
    -- question they have moved past.
    CASE WHEN v_total = 0 THEN 0
         ELSE ROUND((COALESCE(s.answered, 0) + COALESCE(s.timed_out, 0))::NUMERIC
                    * 100 / v_total, 1) END                                            AS progress_percent,
    CASE
      WHEN s.is_complete    THEN 'submitted'
      WHEN s.id IS NOT NULL THEN 'in_progress'
      WHEN m.did_join       THEN 'joined'
      ELSE                       'no_show'
    END                                                                                AS status,
    rk.rank
  FROM merged m
  LEFT JOIN public.profiles pr ON pr.id = m.person_id
  LEFT JOIN scored s           ON s.user_id = m.person_id
  LEFT JOIN ranked rk          ON rk.user_id = m.person_id
  ORDER BY
    CASE WHEN s.is_complete THEN 0 WHEN s.id IS NOT NULL THEN 1 WHEN m.did_join THEN 2 ELSE 3 END,
    rk.rank NULLS LAST,
    COALESCE(NULLIF(btrim(COALESCE(pr.display_name, '')), ''), m.roster_name, m.roster_email);
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_competition_results(UUID) TO authenticated, service_role;

DROP FUNCTION IF EXISTS public.get_competition_question_stats(UUID);

CREATE FUNCTION public.get_competition_question_stats(_comp_id UUID)
RETURNS TABLE (
  question_id      UUID,
  display_order    INTEGER,
  question_text    TEXT,
  topic            TEXT,
  difficulty       TEXT,
  options          JSONB,
  correct_option   INTEGER,
  respondents      INTEGER,   -- students who actually answered
  correct_count    INTEGER,
  incorrect_count  INTEGER,
  timed_out_count  INTEGER,   -- ran out of time ON this question
  skipped_count    INTEGER,   -- never reached it
  percent_correct  NUMERIC,
  avg_time_ms      INTEGER,
  option_counts    JSONB      -- original option order; excludes legacy shuffled answers
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_attempts   INTEGER;
  v_randomized BOOLEAN;
BEGIN
  IF NOT public.can_view_competition(_comp_id) THEN
    RAISE EXCEPTION 'Not authorised to view this competition';
  END IF;

  SELECT COUNT(*)::INTEGER INTO v_attempts
  FROM public.competition_attempts a WHERE a.competition_id = _comp_id;

  SELECT c.randomize_options INTO v_randomized
  FROM public.competitions c WHERE c.id = _comp_id;

  RETURN QUERY
  SELECT
    cq.id,
    cq.display_order,
    cq.question_text,
    cq.topic,
    cq.difficulty,
    cq.options,
    cq.correct_option,
    COALESCE(s.answered, 0)                                  AS respondents,
    COALESCE(s.correct, 0)                                   AS correct_count,
    COALESCE(s.answered, 0) - COALESCE(s.correct, 0)         AS incorrect_count,
    COALESCE(s.timed_out, 0)                                 AS timed_out_count,
    -- Never reached: everyone who started, minus those who answered it and
    -- those who sat on it until the clock ran out.
    GREATEST(0, v_attempts - COALESCE(s.answered, 0) - COALESCE(s.timed_out, 0))
                                                             AS skipped_count,
    CASE WHEN COALESCE(s.answered, 0) = 0 THEN NULL
         ELSE ROUND(s.correct::NUMERIC * 100 / s.answered, 1) END,
    COALESCE(s.avg_ms, 0)                                    AS avg_time_ms,
    jsonb_build_array(
      COALESCE(s.opt0, 0), COALESCE(s.opt1, 0),
      COALESCE(s.opt2, 0), COALESCE(s.opt3, 0)
    )
  FROM public.competition_questions cq
  LEFT JOIN LATERAL (
    SELECT
      COUNT(*) FILTER (WHERE NOT was_timeout)::INTEGER AS answered,
      COUNT(*) FILTER (WHERE was_timeout)::INTEGER     AS timed_out,
      COUNT(*) FILTER (WHERE was_correct)::INTEGER     AS correct,
      COUNT(*) FILTER (WHERE sel = 0)::INTEGER AS opt0,
      COUNT(*) FILTER (WHERE sel = 1)::INTEGER AS opt1,
      COUNT(*) FILTER (WHERE sel = 2)::INTEGER AS opt2,
      COUNT(*) FILTER (WHERE sel = 3)::INTEGER AS opt3,
      -- time_taken_ms is 0 on a timeout and on every answer written by the
      -- pre-081 client; averaging those in would understate the question.
      ROUND(AVG(NULLIF(ms, 0)))::INTEGER AS avg_ms
    FROM (
      SELECT
        (ans ->> 'timed_out') = 'true' AS was_timeout,
        CASE
          WHEN (ans ->> 'timed_out') = 'true' THEN NULL
          -- Post-081: the attempt's own permutation maps it back exactly.
          WHEN a.option_orders ? cq.id::TEXT
            THEN public.competition_original_option(
                   a.option_orders -> cq.id::TEXT,
                   CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                        THEN (ans ->> 'selected_option')::INTEGER END
                 )
          -- Pre-081 on a competition that never shuffled: displayed IS
          -- original, so the answer is attributable after all.
          WHEN NOT COALESCE(v_randomized, FALSE)
            THEN CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                      THEN (ans ->> 'selected_option')::INTEGER END
          -- Pre-081 with a client-side shuffle nobody kept: this answer names
          -- a position, not an option, so it is scored but not attributed.
          ELSE NULL
        END AS sel,
        CASE
          WHEN (ans ->> 'timed_out') = 'true' THEN FALSE
          WHEN a.option_orders ? cq.id::TEXT
            THEN public.competition_original_option(
                   a.option_orders -> cq.id::TEXT,
                   CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                        THEN (ans ->> 'selected_option')::INTEGER END
                 ) = cq.correct_option
          ELSE (ans ->> 'is_correct') = 'true'
        END AS was_correct,
        CASE WHEN (ans ->> 'time_taken_ms') ~ '^\d+$'
             THEN (ans ->> 'time_taken_ms')::INTEGER END   AS ms
      FROM public.competition_attempts a
      CROSS JOIN LATERAL jsonb_array_elements(COALESCE(a.answers, '[]'::jsonb)) ans
      WHERE a.competition_id = _comp_id
        AND (ans ->> 'question_id') = cq.id::TEXT
    ) picks
  ) s ON TRUE
  WHERE cq.competition_id = _comp_id
  ORDER BY cq.display_order, cq.created_at;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_competition_question_stats(UUID) TO authenticated, service_role;
