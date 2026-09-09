-- ============================================================
-- Migration 088: Count answers recorded before per-question
--                timers existed
--
-- 087 split each response into "answered" and "timed out" using
--
--     (ans ->> 'timed_out') = 'true'  AS was_timeout
--
-- which is NULL, not FALSE, for every answer written before 087
-- added the key. NOT NULL is also NULL, so those rows satisfied
-- neither FILTER and vanished from both counts: a question with
-- one real answer reported 0 respondents, 0 timed out and 1
-- skipped.
--
-- get_competition_results got this right by testing
-- IS DISTINCT FROM; only the per-question breakdown used the
-- bare boolean. Coalescing the flag at the point it is derived
-- fixes both FILTERs at once and keeps the two functions
-- agreeing.
-- ============================================================

CREATE OR REPLACE FUNCTION public.get_competition_question_stats(_comp_id UUID)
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
      ROUND(AVG(NULLIF(ms, 0)))::INTEGER AS avg_ms
    FROM (
      SELECT
        -- Answers predating 087 carry no timed_out key. Left as NULL the flag
        -- would fail both "was_timeout" and "NOT was_timeout" and the response
        -- would be counted nowhere at all.
        COALESCE((ans ->> 'timed_out') = 'true', FALSE) AS was_timeout,
        CASE
          WHEN (ans ->> 'timed_out') = 'true' THEN NULL
          -- Post-081: the attempt's own permutation maps it back exactly.
          WHEN a.option_orders ? cq.id::TEXT
            THEN public.competition_original_option(
                   a.option_orders -> cq.id::TEXT,
                   CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                        THEN (ans ->> 'selected_option')::INTEGER END
                 )
          -- Pre-081 on a competition that never shuffled: displayed IS original.
          WHEN NOT COALESCE(v_randomized, FALSE)
            THEN CASE WHEN (ans ->> 'selected_option') ~ '^\d+$'
                      THEN (ans ->> 'selected_option')::INTEGER END
          -- Pre-081 with a client-side shuffle nobody kept: scored, but not
          -- attributable to an option (see 083).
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
