-- ============================================================
-- Migration 083: Grade legacy attempts the only way they can be
--                graded, and stop the org roll-up disagreeing
--                with the competition it rolls up
--
-- Found by checking 082 against production data: an attempt on
-- CUMSA ANATOMY COMPETITION stores selected_option = 3 with
-- correct_option = 0, yet is_correct = true and score = 1. Both
-- are right. The pre-081 Flutter client shuffled options
-- CLIENT-side (applyRandomization, seeded from user id +
-- competition id), rewrote correct_option to the shuffled
-- position, and then stored the DISPLAYED index — while never
-- persisting the permutation anywhere.
--
-- So for an attempt recorded before 081 against a competition
-- with randomize_options = true, selected_option lives in a
-- coordinate space that no longer exists. Re-deriving
-- correctness from it, as 080 and 082 both did, silently marks
-- correct answers wrong: that one attempt read 0% on the results
-- page and 100% on the dashboard.
--
-- The discriminator is exact. start_competition_attempt() in 081
-- always writes an option_orders entry per question — a shuffle
-- when randomize_options is on, the identity permutation when it
-- is off — so:
--
--   option_orders HAS the question  -> post-081. Re-derive
--     through the permutation: server-recorded, and a tampered
--     client cannot inflate it.
--   option_orders LACKS the question -> pre-081. Trust the
--     stored is_correct flag. It is client-written, but it is
--     the only surviving record of what the student was shown,
--     and it is already what score and the leaderboard use.
--
-- option_counts (the "which distractor pulled them away" tally)
-- cannot be rescued the same way: a legacy shuffled answer of
-- "B" means a different option for every student. Those are now
-- left OUT of the per-option tally rather than pooled into
-- nonsense, while still counting toward respondents and
-- correctness. The tally is exact for every competition run
-- since 081, and for any competition that never shuffled.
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
          WHERE CASE
                  WHEN a.option_orders ? (ans ->> 'question_id')
                    THEN public.competition_original_option(
                           a.option_orders -> (ans ->> 'question_id'),
                           CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                                THEN (ans ->> 'selected_option')::INTEGER END
                         ) = cq.correct_option
                  -- Pre-081: the permutation was never persisted, so the
                  -- recorded verdict is all there is.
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
  option_counts    JSONB   -- original option order; excludes legacy shuffled answers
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
      COUNT(*) FILTER (WHERE was_correct)::INTEGER AS correct,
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
        CASE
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
          -- a position, not an option. Counted as a response and graded from
          -- is_correct, but deliberately not attributed to an option.
          ELSE NULL
        END AS sel,
        CASE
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

-- ─── 3. One definition of "average", not two ─────────────────────────────────
-- The roll-up averaged competition_attempts.score, which is whatever the
-- client wrote pre-081 and what the server computed after. That is a second
-- definition of correctness sitting next to get_competition_overview's, and
-- the two disagreed in production. It now calls the same function the detail
-- page does, so they cannot drift again. Five rows, so five calls.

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
    SELECT a.* FROM public.competition_attempts a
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
                 'participants',    ov.joined_count,
                 'submissions',     ov.submitted_count,
                 'average_percent', ov.average_percent
               ) AS x
        FROM comps c
        CROSS JOIN LATERAL public.get_competition_overview(c.id) ov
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
