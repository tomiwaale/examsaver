-- ============================================================
-- Migration 080: Competition results, roster, auto-transitions
--                and lifecycle notifications
--
-- Everything an organisation needs *after* it has built a
-- competition, which until now did not exist:
--
--   1. competition_roster — the class list. Orgs pre-register
--      students by email so "who never showed up" is answerable.
--   2. Analytics RPCs — overview, per-question difficulty, score
--      distribution, and a per-participant results table that
--      doubles as the CSV export and the live monitor feed.
--   3. Auto-transitions — a per-minute sweep that flips
--      published -> live at starts_at and live -> ended at
--      ends_at, so a competition no longer depends on an admin
--      being awake.
--   4. competition_notifications — idempotency log + dispatch
--      for "starts in 1 hour", "it's live", "results are out"
--      and roster invites, sent by the send-competition-
--      notifications edge function.
--   5. Realtime — competition_attempts / _participants added to
--      the publication so the org live monitor is a subscription
--      rather than a poll.
--
-- Depends on: 039 (has_org_role / is_platform_admin), 040, 041,
--             068 (public.call_edge_function).
--
-- SUPERSEDED IN PART BY 082. 081 moved grading into the database
-- and made answers[].selected_option a position in each
-- student's own shuffled option order rather than the question's
-- original index. The two analytics functions here read it the
-- pre-081 way; 082 re-points them at
-- competition_original_option(). Read 082 before changing the
-- grading in get_competition_results() or
-- get_competition_question_stats(). Likewise
-- transition_due_competitions(), which 082 narrows to starting
-- competitions only — 081's expire_competition_attempts() owns
-- ending them.
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- ═══════════════════════════════════════════════════════════════════════════
-- 0. Access helpers
-- ═══════════════════════════════════════════════════════════════════════════

-- The analytics RPCs below are SECURITY DEFINER (they read every attempt for a
-- competition, which no single caller's RLS grants). They are called two ways:
--   * from the admin app's API routes with the service-role key, which have
--     already checked org membership themselves; and
--   * potentially from a signed-in org member's own session.
-- auth.uid() is NULL in the service-role case, so has_org_role alone would
-- reject the admin app. is_service_context() separates a trusted service-role
-- or direct-database caller from every API caller that is not one.
CREATE OR REPLACE FUNCTION public.is_service_context()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  v_role   TEXT;
  v_claims TEXT;
BEGIN
  v_claims := current_setting('request.jwt.claims', true);

  -- Two independent signals say "service role", and only one of them has to
  -- survive: the JWT PostgREST verified, and the `role` GUC it SET LOCALs per
  -- request. The GUC is the more robust of the two here because, unlike
  -- current_user, it is not rewritten when a SECURITY DEFINER function such as
  -- can_view_competition() takes over.
  IF v_claims IS NOT NULL AND v_claims <> '' THEN
    BEGIN
      v_role := v_claims::jsonb ->> 'role';
    EXCEPTION WHEN OTHERS THEN
      v_role := NULL;
    END;

    IF v_role = 'service_role' THEN
      RETURN TRUE;
    END IF;

    -- Claims that name any other role: an API caller, never a service context.
    RETURN FALSE;
  END IF;

  v_role := COALESCE(current_setting('role', true), 'none');

  IF v_role = 'service_role' THEN
    RETURN TRUE;
  END IF;

  -- A request with no JWT at all still lands on `anon`, so the absence of
  -- claims is not on its own evidence of a trusted caller.
  IF v_role <> 'none' AND v_role <> '' THEN
    RETURN FALSE;
  END IF;

  -- No API role and no claims: pg_cron, psql, the SQL editor.
  RETURN TRUE;
END;
$$;

REVOKE ALL ON FUNCTION public.is_service_context() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_service_context() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.can_view_competition(_comp_id UUID)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_service_context()
      OR public.is_platform_admin()
      OR EXISTS (
           SELECT 1 FROM public.competitions c
           WHERE c.id = _comp_id AND public.has_org_role(c.org_id, 'viewer')
         );
$$;

GRANT EXECUTE ON FUNCTION public.can_view_competition(UUID) TO authenticated, service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. Roster — the class list
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE public.competition_roster (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id UUID NOT NULL REFERENCES public.competitions(id) ON DELETE CASCADE,
  -- Always stored lower-cased (normalise_competition_roster_email below), so
  -- the unique index and every profiles lookup can compare directly.
  email          TEXT NOT NULL,
  full_name      TEXT,
  external_id    TEXT,                -- matric number / student id / class
  -- Resolved to an ExamSaver account when one exists for this email, now or
  -- later (see the profiles back-fill trigger).
  user_id        UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  added_by       UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  invited_at     TIMESTAMPTZ,         -- when the invite email actually went out
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (competition_id, email)
);

CREATE INDEX idx_comp_roster_competition ON public.competition_roster (competition_id);
CREATE INDEX idx_comp_roster_user        ON public.competition_roster (user_id);
CREATE INDEX idx_comp_roster_email       ON public.competition_roster (email);
CREATE INDEX idx_comp_roster_uninvited   ON public.competition_roster (competition_id)
  WHERE invited_at IS NULL;

-- Normalise the email and resolve it to an account in one BEFORE trigger.
CREATE OR REPLACE FUNCTION public.normalise_competition_roster_email()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  NEW.email := lower(btrim(NEW.email));

  IF NEW.user_id IS NULL THEN
    SELECT p.id INTO NEW.user_id
    FROM public.profiles p
    WHERE lower(p.email) = NEW.email
    LIMIT 1;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER competition_roster_normalise
  BEFORE INSERT OR UPDATE OF email ON public.competition_roster
  FOR EACH ROW EXECUTE FUNCTION public.normalise_competition_roster_email();

-- A student rostered before they had an account: link them the moment the
-- account exists, so "no show" never means "we just couldn't match them".
CREATE OR REPLACE FUNCTION public.link_roster_entries_to_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.email IS NULL OR NEW.email = '' THEN
    RETURN NEW;
  END IF;

  BEGIN
    UPDATE public.competition_roster
    SET user_id = NEW.id
    WHERE email = lower(NEW.email)
      AND (user_id IS NULL OR user_id <> NEW.id);
  EXCEPTION WHEN OTHERS THEN
    -- Never let roster bookkeeping block a signup.
    RAISE WARNING 'link_roster_entries_to_profile failed for %: % (%)', NEW.id, SQLERRM, SQLSTATE;
  END;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_profile_link_competition_roster ON public.profiles;
CREATE TRIGGER on_profile_link_competition_roster
  AFTER INSERT OR UPDATE OF email ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.link_roster_entries_to_profile();

ALTER TABLE public.competition_roster ENABLE ROW LEVEL SECURITY;

CREATE POLICY "roster_select"
  ON public.competition_roster FOR SELECT
  USING (
    user_id = auth.uid()
    OR public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id AND public.has_org_role(c.org_id, 'viewer')
    )
  );

CREATE POLICY "roster_insert"
  ON public.competition_roster FOR INSERT
  WITH CHECK (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id AND public.has_org_role(c.org_id, 'editor')
    )
  );

CREATE POLICY "roster_update"
  ON public.competition_roster FOR UPDATE
  USING (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id AND public.has_org_role(c.org_id, 'editor')
    )
  );

CREATE POLICY "roster_delete"
  ON public.competition_roster FOR DELETE
  USING (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id AND public.has_org_role(c.org_id, 'editor')
    )
  );

-- ═══════════════════════════════════════════════════════════════════════════
-- 2. Analytics
-- ═══════════════════════════════════════════════════════════════════════════
-- Every function below re-derives correctness from
-- competition_questions.correct_option rather than trusting the client-written
-- answers[].is_correct flag, so a tampered client cannot inflate a report.
--
-- All attempts count toward question stats, complete or not: an abandoned
-- attempt's answers are still real signal about a question's difficulty, and
-- during a live event they are the only signal there is.

-- ── 2a. Per-participant results ─────────────────────────────────────────────
-- One row per person who is either on the roster or in the competition. Feeds
-- the results table, the CSV export and the live monitor.
--
-- status:
--   submitted   — finished and scored
--   in_progress — started, not yet submitted
--   joined      — joined but never opened the quiz
--   no_show     — on the roster, never joined
CREATE OR REPLACE FUNCTION public.get_competition_results(_comp_id UUID)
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
    -- Students may remove their own participant row (participant_delete_self
    -- in 041). A submitted attempt is a real, graded result and must not
    -- disappear from the org's report because of that, so attempt owners are
    -- folded back in here.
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
  -- FULL OUTER JOIN so a walk-in who was never rostered and a rostered student
  -- who never joined both appear exactly once. Roster rows with an unresolved
  -- user_id stay unmatched (NULL never equals NULL), which is what we want.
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
  -- Correctness is re-derived from competition_questions.correct_option rather
  -- than read from the client-written answers[].is_correct flag, so a tampered
  -- client cannot inflate its own report. Ranking uses the same recomputed
  -- number as the score column, so the two can never disagree.
  scored AS (
    SELECT
      a.id, a.user_id, a.started_at, a.submitted_at, a.is_complete,
      COALESCE(t.answered, 0) AS answered,
      COALESCE(t.correct, 0)  AS correct
    FROM public.competition_attempts a
    LEFT JOIN LATERAL (
      SELECT
        COUNT(*)::INTEGER AS answered,
        COUNT(*) FILTER (
          WHERE (ans->>'selected_option') ~ '^\d+$'
            AND (ans->>'selected_option')::INTEGER = cq.correct_option
        )::INTEGER AS correct
      FROM jsonb_array_elements(COALESCE(a.answers, '[]'::jsonb)) ans
      JOIN public.competition_questions cq
        ON cq.competition_id = _comp_id
       AND cq.id::TEXT = (ans->>'question_id')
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
    COALESCE(s.correct, 0)                                                             AS correct_count,
    v_total                                                                            AS total_questions,
    CASE WHEN s.id IS NULL OR v_total = 0 THEN NULL
         ELSE ROUND(s.correct::NUMERIC * 100 / v_total, 1) END                         AS percent,
    CASE WHEN v_total = 0 THEN 0
         ELSE ROUND(COALESCE(s.answered, 0)::NUMERIC * 100 / v_total, 1) END           AS progress_percent,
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

-- ── 2b. Headline numbers ────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_competition_overview(_comp_id UUID)
RETURNS TABLE (
  question_count       INTEGER,
  roster_count         INTEGER,
  joined_count         INTEGER,
  started_count        INTEGER,
  submitted_count      INTEGER,
  in_progress_count    INTEGER,
  no_show_count        INTEGER,
  completion_rate      NUMERIC,  -- submitted / joined, %
  turnout_rate         NUMERIC,  -- joined / roster, % (NULL when no roster)
  average_score        NUMERIC,
  average_percent      NUMERIC,
  median_percent       NUMERIC,
  highest_score        INTEGER,
  lowest_score         INTEGER,
  pass_count           INTEGER,  -- >= 50%
  pass_rate            NUMERIC,
  average_duration_sec INTEGER,
  first_submission_at  TIMESTAMPTZ,
  last_submission_at   TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_roster    INTEGER;
  v_questions INTEGER;
BEGIN
  IF NOT public.can_view_competition(_comp_id) THEN
    RAISE EXCEPTION 'Not authorised to view this competition';
  END IF;

  SELECT COUNT(*)::INTEGER INTO v_roster
  FROM public.competition_roster WHERE competition_id = _comp_id;

  SELECT COUNT(*)::INTEGER INTO v_questions
  FROM public.competition_questions WHERE competition_id = _comp_id;

  RETURN QUERY
  WITH res AS (
    SELECT * FROM public.get_competition_results(_comp_id)
  ),
  done AS (
    SELECT * FROM res WHERE res.status = 'submitted'
  ),
  agg AS (
    SELECT
      COUNT(*) FILTER (WHERE res.status <> 'no_show')::INTEGER                       AS joined,
      COUNT(*) FILTER (WHERE res.status IN ('submitted', 'in_progress'))::INTEGER    AS started,
      COUNT(*) FILTER (WHERE res.status = 'submitted')::INTEGER                      AS submitted,
      COUNT(*) FILTER (WHERE res.status = 'in_progress')::INTEGER                    AS in_progress,
      COUNT(*) FILTER (WHERE res.status = 'no_show')::INTEGER                        AS no_show
    FROM res
  ),
  perf AS (
    SELECT
      ROUND(AVG(done.correct_count)::NUMERIC, 1)                                     AS avg_score,
      ROUND(AVG(done.percent)::NUMERIC, 1)                                           AS avg_percent,
      ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (
              ORDER BY done.percent::DOUBLE PRECISION)::NUMERIC, 1)                  AS median_percent,
      MAX(done.correct_count)                                                        AS high,
      MIN(done.correct_count)                                                        AS low,
      COUNT(*) FILTER (WHERE done.percent >= 50)::INTEGER                            AS passes,
      COUNT(*)::INTEGER                                                              AS n,
      ROUND(AVG(done.duration_seconds))::INTEGER                                     AS avg_duration,
      MIN(done.submitted_at)                                                         AS first_at,
      MAX(done.submitted_at)                                                         AS last_at
    FROM done
  )
  SELECT
    v_questions,
    v_roster,
    agg.joined,
    agg.started,
    agg.submitted,
    agg.in_progress,
    agg.no_show,
    CASE WHEN agg.joined = 0 THEN 0
         ELSE ROUND(agg.submitted::NUMERIC * 100 / agg.joined, 1) END,
    CASE WHEN v_roster = 0 THEN NULL
         ELSE ROUND(agg.joined::NUMERIC * 100 / v_roster, 1) END,
    perf.avg_score,
    perf.avg_percent,
    perf.median_percent,
    perf.high,
    perf.low,
    perf.passes,
    CASE WHEN perf.n = 0 THEN NULL
         ELSE ROUND(perf.passes::NUMERIC * 100 / perf.n, 1) END,
    perf.avg_duration,
    perf.first_at,
    perf.last_at
  FROM agg CROSS JOIN perf;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_competition_overview(UUID) TO authenticated, service_role;

-- ── 2c. Per-question difficulty ─────────────────────────────────────────────
-- "87% got Q7 wrong", plus which distractor pulled them away.
CREATE OR REPLACE FUNCTION public.get_competition_question_stats(_comp_id UUID)
RETURNS TABLE (
  question_id      UUID,
  display_order    INTEGER,
  question_text    TEXT,
  topic            TEXT,
  difficulty       TEXT,
  options          JSONB,
  correct_option   INTEGER,
  respondents      INTEGER,
  correct_count    INTEGER,
  incorrect_count  INTEGER,
  skipped_count    INTEGER,
  percent_correct  NUMERIC,
  avg_time_ms      INTEGER,
  option_counts    JSONB   -- [n_for_A, n_for_B, n_for_C, n_for_D]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_attempts INTEGER;
BEGIN
  IF NOT public.can_view_competition(_comp_id) THEN
    RAISE EXCEPTION 'Not authorised to view this competition';
  END IF;

  SELECT COUNT(*)::INTEGER INTO v_attempts
  FROM public.competition_attempts a WHERE a.competition_id = _comp_id;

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
    GREATEST(0, v_attempts - COALESCE(s.answered, 0))        AS skipped_count,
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
      COUNT(*)::INTEGER AS answered,
      COUNT(*) FILTER (WHERE sel = cq.correct_option)::INTEGER AS correct,
      COUNT(*) FILTER (WHERE sel = 0)::INTEGER AS opt0,
      COUNT(*) FILTER (WHERE sel = 1)::INTEGER AS opt1,
      COUNT(*) FILTER (WHERE sel = 2)::INTEGER AS opt2,
      COUNT(*) FILTER (WHERE sel = 3)::INTEGER AS opt3,
      -- time_taken_ms is only recorded on the question the student was on when
      -- the answer was persisted; the rest are written as 0. Averaging the
      -- zeros in would understate every question, so they are excluded.
      ROUND(AVG(NULLIF(ms, 0)))::INTEGER AS avg_ms
    FROM (
      SELECT
        CASE WHEN (ans->>'selected_option') ~ '^\d+$'
             THEN (ans->>'selected_option')::INTEGER END AS sel,
        CASE WHEN (ans->>'time_taken_ms') ~ '^\d+$'
             THEN (ans->>'time_taken_ms')::INTEGER END   AS ms
      FROM public.competition_attempts a
      CROSS JOIN LATERAL jsonb_array_elements(COALESCE(a.answers, '[]'::jsonb)) ans
      WHERE a.competition_id = _comp_id
        AND (ans->>'question_id') = cq.id::TEXT
    ) picks
  ) s ON TRUE
  WHERE cq.competition_id = _comp_id
  ORDER BY cq.display_order, cq.created_at;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_competition_question_stats(UUID) TO authenticated, service_role;

-- ── 2d. Score distribution ──────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_competition_score_distribution(
  _comp_id UUID,
  _buckets INTEGER DEFAULT 10
)
RETURNS TABLE (
  bucket            INTEGER,
  lower_percent     INTEGER,
  upper_percent     INTEGER,
  label             TEXT,
  participant_count INTEGER
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  v_buckets INTEGER := GREATEST(2, LEAST(20, COALESCE(_buckets, 10)));
  v_width   NUMERIC;
BEGIN
  IF NOT public.can_view_competition(_comp_id) THEN
    RAISE EXCEPTION 'Not authorised to view this competition';
  END IF;

  v_width := 100.0 / v_buckets;

  RETURN QUERY
  WITH scored AS (
    SELECT percent FROM public.get_competition_results(_comp_id)
    WHERE status = 'submitted' AND percent IS NOT NULL
  ),
  buckets AS (
    SELECT generate_series(0, v_buckets - 1) AS b
  )
  SELECT
    bk.b,
    ROUND(bk.b * v_width)::INTEGER,
    ROUND((bk.b + 1) * v_width)::INTEGER,
    ROUND(bk.b * v_width)::INTEGER || '-' || ROUND((bk.b + 1) * v_width)::INTEGER || '%',
    (
      SELECT COUNT(*)::INTEGER FROM scored s
      -- The top bucket is closed on the right so a perfect 100% lands in it
      -- rather than in a phantom bucket of its own.
      WHERE LEAST(FLOOR(s.percent / v_width)::INTEGER, v_buckets - 1) = bk.b
    )
  FROM buckets bk
  ORDER BY bk.b;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_competition_score_distribution(UUID, INTEGER) TO authenticated, service_role;

-- ── 2e. Org-level roll-up ───────────────────────────────────────────────────
-- Powers the org dashboard overview, which until now was a placeholder with a
-- hard-coded zero.
CREATE OR REPLACE FUNCTION public.get_org_competition_overview(_org_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_result JSONB;
BEGIN
  IF NOT (public.is_service_context()
          OR public.is_platform_admin()
          OR public.has_org_role(_org_id, 'viewer')) THEN
    RAISE EXCEPTION 'Not authorised to view this organisation';
  END IF;

  WITH comps AS (
    SELECT c.* FROM public.competitions c WHERE c.org_id = _org_id
  ),
  attempts AS (
    SELECT a.*, c.id AS comp_id
    FROM public.competition_attempts a
    JOIN comps c ON c.id = a.competition_id
  ),
  parts AS (
    SELECT p.* FROM public.competition_participants p
    JOIN comps c ON c.id = p.competition_id
  )
  SELECT jsonb_build_object(
    'total_competitions',  (SELECT COUNT(*) FROM comps),
    'draft_count',         (SELECT COUNT(*) FROM comps WHERE status = 'draft'),
    'published_count',     (SELECT COUNT(*) FROM comps WHERE status = 'published'),
    'live_count',          (SELECT COUNT(*) FROM comps WHERE status = 'live'),
    'ended_count',         (SELECT COUNT(*) FROM comps WHERE status = 'ended'),
    'question_count',      (SELECT COUNT(*) FROM public.competition_questions q
                              WHERE q.competition_id IN (SELECT id FROM comps)),
    'roster_count',        (SELECT COUNT(*) FROM public.competition_roster r
                              WHERE r.competition_id IN (SELECT id FROM comps)),
    'total_participants',  (SELECT COUNT(*) FROM parts),
    'unique_participants', (SELECT COUNT(DISTINCT user_id) FROM parts),
    'total_submissions',   (SELECT COUNT(*) FROM attempts WHERE is_complete),
    'completion_rate',     CASE WHEN (SELECT COUNT(*) FROM parts) = 0 THEN NULL
                                ELSE ROUND((SELECT COUNT(*) FROM attempts WHERE is_complete)::NUMERIC
                                           * 100 / (SELECT COUNT(*) FROM parts), 1) END,
    'live', (
      SELECT COALESCE(jsonb_agg(x ORDER BY x->>'starts_at'), '[]'::jsonb) FROM (
        SELECT jsonb_build_object(
                 'id', c.id, 'title', c.title, 'status', c.status,
                 'starts_at', c.starts_at, 'ends_at', c.ends_at,
                 'participants', (SELECT COUNT(*) FROM parts p WHERE p.competition_id = c.id),
                 'submissions',  (SELECT COUNT(*) FROM attempts a
                                    WHERE a.competition_id = c.id AND a.is_complete)
               ) AS x
        FROM comps c WHERE c.status = 'live'
      ) t
    ),
    'upcoming', (
      SELECT COALESCE(jsonb_agg(x ORDER BY x->>'starts_at'), '[]'::jsonb) FROM (
        SELECT jsonb_build_object(
                 'id', c.id, 'title', c.title, 'status', c.status,
                 'starts_at', c.starts_at, 'ends_at', c.ends_at,
                 'participants', (SELECT COUNT(*) FROM parts p WHERE p.competition_id = c.id),
                 'roster',       (SELECT COUNT(*) FROM public.competition_roster r
                                    WHERE r.competition_id = c.id)
               ) AS x
        FROM comps c
        WHERE c.status = 'published' AND (c.starts_at IS NULL OR c.starts_at > NOW())
        ORDER BY c.starts_at NULLS LAST
        LIMIT 5
      ) t
    ),
    'recent', (
      SELECT COALESCE(jsonb_agg(x ORDER BY x->>'ended_sort' DESC), '[]'::jsonb) FROM (
        SELECT jsonb_build_object(
                 'id', c.id, 'title', c.title, 'status', c.status,
                 'ended_sort',  COALESCE(c.ends_at, c.updated_at),
                 'ends_at',     c.ends_at,
                 'participants', (SELECT COUNT(*) FROM parts p WHERE p.competition_id = c.id),
                 'submissions',  (SELECT COUNT(*) FROM attempts a
                                    WHERE a.competition_id = c.id AND a.is_complete),
                 'average_percent', (
                   SELECT ROUND(AVG(a.score)::NUMERIC * 100
                                / NULLIF((SELECT COUNT(*) FROM public.competition_questions q
                                            WHERE q.competition_id = c.id), 0), 1)
                   FROM attempts a WHERE a.competition_id = c.id AND a.is_complete
                 )
               ) AS x
        FROM comps c
        WHERE c.status = 'ended'
        ORDER BY COALESCE(c.ends_at, c.updated_at) DESC
        LIMIT 5
      ) t
    )
  ) INTO v_result;

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_org_competition_overview(UUID) TO authenticated, service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 3. Notifications — idempotency log + dispatch
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE public.competition_notifications (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id  UUID NOT NULL REFERENCES public.competitions(id) ON DELETE CASCADE,
  kind            TEXT NOT NULL
                    CHECK (kind IN ('invite', 'starting_soon', 'live', 'results')),
  status          TEXT NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending', 'sent', 'failed', 'skipped')),
  recipient_count INTEGER NOT NULL DEFAULT 0,
  push_sent       INTEGER NOT NULL DEFAULT 0,
  push_failed     INTEGER NOT NULL DEFAULT 0,
  email_sent      INTEGER NOT NULL DEFAULT 0,
  email_failed    INTEGER NOT NULL DEFAULT 0,
  error           TEXT,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  sent_at         TIMESTAMPTZ
);

CREATE INDEX idx_comp_notifications_competition ON public.competition_notifications (competition_id, kind);

-- The three automatic announcements fire exactly once per competition — the
-- unique index, not the caller, is what guarantees it, so two cron ticks
-- racing each other still send one message. 'invite' is deliberately excluded:
-- an org adds students to the roster in waves and each wave needs its own send.
CREATE UNIQUE INDEX idx_comp_notifications_once
  ON public.competition_notifications (competition_id, kind)
  WHERE kind IN ('starting_soon', 'live', 'results');

ALTER TABLE public.competition_notifications ENABLE ROW LEVEL SECURITY;

CREATE POLICY "comp_notif_select"
  ON public.competition_notifications FOR SELECT
  USING (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id AND public.has_org_role(c.org_id, 'viewer')
    )
  );
-- Writes are service-role only (the edge function and the triggers below).

-- Claim-then-send: the INSERT is the lock. If it conflicts, another caller has
-- already dispatched this announcement and we do nothing.
CREATE OR REPLACE FUNCTION public.enqueue_competition_notification(
  _comp_id UUID,
  _kind    TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id UUID;
BEGIN
  INSERT INTO public.competition_notifications (competition_id, kind)
  VALUES (_comp_id, _kind)
  ON CONFLICT DO NOTHING
  RETURNING id INTO v_id;

  IF v_id IS NULL THEN
    RETURN NULL;   -- already announced
  END IF;

  BEGIN
    PERFORM public.call_edge_function(
      'send-competition-notifications',
      jsonb_build_object('competition_id', _comp_id, 'kind', _kind, 'notification_id', v_id)
    );
  EXCEPTION WHEN OTHERS THEN
    -- Dispatch must never abort the status change that triggered it.
    RAISE WARNING 'enqueue_competition_notification(%, %) failed: % (%)',
      _comp_id, _kind, SQLERRM, SQLSTATE;
  END;

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.enqueue_competition_notification(UUID, TEXT) FROM PUBLIC, anon, authenticated;
-- The admin app dispatches roster invites through this RPC rather than calling
-- the edge function itself, so the cron secret never has to leave Vault.
GRANT EXECUTE ON FUNCTION public.enqueue_competition_notification(UUID, TEXT) TO service_role;

-- Announce on every status change, however it was made — the auto-transition
-- sweep below, the admin's "Go live" button, or a direct DB edit.
CREATE OR REPLACE FUNCTION public.announce_competition_status_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF NEW.status = 'live' THEN
      PERFORM public.enqueue_competition_notification(NEW.id, 'live');
    ELSIF NEW.status = 'ended' THEN
      PERFORM public.enqueue_competition_notification(NEW.id, 'results');
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS competitions_announce_status ON public.competitions;
CREATE TRIGGER competitions_announce_status
  AFTER UPDATE OF status ON public.competitions
  FOR EACH ROW EXECUTE FUNCTION public.announce_competition_status_change();

-- ═══════════════════════════════════════════════════════════════════════════
-- 4. Auto-transitions
-- ═══════════════════════════════════════════════════════════════════════════
-- starts_at / ends_at were decorative: going live was a button, so a
-- competition scheduled for 09:00 started whenever an admin happened to be
-- awake. This sweep runs every minute and moves each competition through its
-- own schedule.
--
-- Deliberately conservative in one place: a competition with a starts_at but
-- NO ends_at is never auto-ended. Its window is open-ended by definition, and
-- guessing a close time (start + duration, say) would cut off an event an org
-- meant to leave running for days. The dashboard says so where ends_at is
-- blank.
CREATE OR REPLACE FUNCTION public.transition_due_competitions()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_started  INTEGER := 0;
  v_ended    INTEGER := 0;
  v_expired  INTEGER := 0;
  v_soon     INTEGER := 0;
  v_now      TIMESTAMPTZ := NOW();
BEGIN
  -- published → live: the start time has arrived and the window is still open.
  WITH due AS (
    UPDATE public.competitions
    SET status = 'live'
    WHERE status = 'published'
      AND starts_at IS NOT NULL
      AND starts_at <= v_now
      AND (ends_at IS NULL OR ends_at > v_now)
    RETURNING id
  )
  SELECT COUNT(*)::INTEGER INTO v_started FROM due;

  -- live → ended: the window has closed.
  WITH due AS (
    UPDATE public.competitions
    SET status = 'ended'
    WHERE status = 'live'
      AND ends_at IS NOT NULL
      AND ends_at <= v_now
    RETURNING id
  )
  SELECT COUNT(*)::INTEGER INTO v_ended FROM due;

  -- published → ended: the whole window elapsed without the competition ever
  -- going live (nobody was watching, or it was published after ends_at).
  WITH due AS (
    UPDATE public.competitions
    SET status = 'ended'
    WHERE status = 'published'
      AND ends_at IS NOT NULL
      AND ends_at <= v_now
    RETURNING id
  )
  SELECT COUNT(*)::INTEGER INTO v_expired FROM due;

  -- "Starts in about an hour" — the only announcement not driven by a status
  -- change, so it is enqueued here. enqueue_* is idempotent, so a competition
  -- sitting in the window for the next sixty ticks is still announced once.
  SELECT COUNT(*)::INTEGER INTO v_soon FROM (
    SELECT public.enqueue_competition_notification(c.id, 'starting_soon') AS enqueued
    FROM public.competitions c
    WHERE c.status = 'published'
      AND c.starts_at IS NOT NULL
      AND c.starts_at > v_now
      AND c.starts_at <= v_now + INTERVAL '1 hour'
  ) t
  WHERE t.enqueued IS NOT NULL;

  RETURN jsonb_build_object(
    'ran_at',           v_now,
    'went_live',        v_started,
    'ended',            v_ended,
    'expired_unstarted',v_expired,
    'starting_soon',    v_soon
  );
END;
$$;

REVOKE ALL ON FUNCTION public.transition_due_competitions() FROM PUBLIC, anon, authenticated;

-- Every minute. Each tick is a no-op index scan when nothing is due.
SELECT cron.unschedule('transition-due-competitions')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'transition-due-competitions');

SELECT cron.schedule(
  'transition-due-competitions',
  '* * * * *',
  $cron$SELECT public.transition_due_competitions();$cron$
);

-- ═══════════════════════════════════════════════════════════════════════════
-- 5. Realtime — the org live monitor
-- ═══════════════════════════════════════════════════════════════════════════
-- Mirrors 019's treatment of the challenge tables. REPLICA IDENTITY FULL is
-- required for Realtime to evaluate RLS against UPDATE and DELETE payloads;
-- without it an org admin watching a competition receives inserts only, and
-- every submission (an UPDATE) would be invisible.

ALTER TABLE public.competition_attempts     REPLICA IDENTITY FULL;
ALTER TABLE public.competition_participants REPLICA IDENTITY FULL;

-- Tolerant of both "already published" and a publication declared FOR ALL
-- TABLES, neither of which is a problem: the tables end up published either
-- way, and a live monitor is not worth failing a migration over.
DO $$
BEGIN
  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.competition_attempts;
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'competition_attempts not added to supabase_realtime: %', SQLERRM;
  END;

  BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.competition_participants;
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'competition_participants not added to supabase_realtime: %', SQLERRM;
  END;
END $$;
