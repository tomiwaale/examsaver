-- ============================================================
-- Migration 082: Make the org analytics agree with 081's
--                server-side grading
--
-- 081 moved grading into the database and, with it, changed what
-- competition_attempts.answers means:
--
--   * selected_option is now the index the student TAPPED — a
--     position in their own shuffled option order — not the
--     question's original option index. The permutation lives in
--     competition_attempts.option_orders, keyed by question id.
--   * is_correct is now written by submit_competition_answer(),
--     so it is trustworthy for the first time.
--
-- 080's analytics compared selected_option directly against
-- competition_questions.correct_option. That was right before
-- 081 and wrong after it: with randomize_options on, every
-- student has a different mapping, so scores would be wrong and
-- the per-option distribution ("which distractor pulled them
-- away") would be meaningless — it would pool answers that mean
-- different things for different students.
--
-- This migration re-points both readers at
-- competition_original_option(), which returns the displayed
-- index unchanged when there is no permutation — so attempts
-- recorded before 081 still grade correctly and no backfill is
-- needed.
--
-- Correctness is still re-derived from correct_option rather
-- than read off answers[].is_correct. It costs nothing, it keeps
-- one definition of "correct" across every report, and rows
-- written by the pre-081 client are still client-authored.
--
-- Also narrows transition_due_competitions(): 081's
-- expire_competition_attempts() sweep already ends competitions
-- whose window has closed, and it does so *after* finalising the
-- attempts still in flight — which is the order that makes the
-- "results are out" announcement carry complete scores. Ending
-- is now owned there; starting is owned here.
-- ============================================================

-- ─── 1. Per-participant results ──────────────────────────────────────────────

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
    -- 081 stopped students leaving once an attempt exists, but rows predating
    -- it can still be orphaned, and a graded attempt must never fall out of
    -- the org's report.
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
      COALESCE(t.answered, 0) AS answered,
      COALESCE(t.correct, 0)  AS correct
    FROM public.competition_attempts a
    LEFT JOIN LATERAL (
      SELECT
        COUNT(*)::INTEGER AS answered,
        COUNT(*) FILTER (
          -- Displayed index -> this attempt's own option order -> original
          -- index, then compared with the key. Returns the index unchanged
          -- when the attempt has no permutation.
          WHERE public.competition_original_option(
                  a.option_orders -> (ans ->> 'question_id'),
                  CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                       THEN (ans ->> 'selected_option')::INTEGER END
                ) = cq.correct_option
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

-- ─── 2. Per-question difficulty ──────────────────────────────────────────────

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
  option_counts    JSONB   -- [n_for_A, n_for_B, n_for_C, n_for_D], original order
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
      -- time_taken_ms is only recorded against the question the student was on
      -- when the answer was persisted; the rest are written as 0. Averaging
      -- the zeros in would understate every question, so they are excluded.
      ROUND(AVG(NULLIF(ms, 0)))::INTEGER AS avg_ms
    FROM (
      SELECT
        -- Normalised to the question's own option order before counting.
        -- Without this the tally pools answers that mean different things:
        -- "B" is a different option for every student who got a different
        -- shuffle, and the distractor analysis becomes noise.
        public.competition_original_option(
          a.option_orders -> cq.id::TEXT,
          CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
               THEN (ans ->> 'selected_option')::INTEGER END
        ) AS sel,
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

-- ─── 3. Hand ending back to 081's sweep ──────────────────────────────────────
-- Starting is still owned here: expire_competition_attempts() never moves a
-- competition to 'live', so without this a scheduled competition would still
-- wait for someone to press the button.
--
-- Ending is not, any more. Doing it here would race 081's sweep and could win,
-- flipping a competition to 'ended' — and firing "results are out" — while
-- attempts were still open and ungraded.
CREATE OR REPLACE FUNCTION public.transition_due_competitions()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_started INTEGER := 0;
  v_soon    INTEGER := 0;
  v_now     TIMESTAMPTZ := NOW();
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

  -- "Starts in about an hour" — the only announcement not driven by a status
  -- change, so it is enqueued here. enqueue_* claims its row with a unique
  -- index, so a competition sitting in this window for the next sixty ticks is
  -- still announced exactly once.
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
    'ran_at',        v_now,
    'went_live',     v_started,
    'starting_soon', v_soon
  );
END;
$$;

REVOKE ALL ON FUNCTION public.transition_due_competitions() FROM PUBLIC, anon, authenticated;
