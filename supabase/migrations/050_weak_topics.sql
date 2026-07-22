-- ============================================================
-- Migration 050: Weak-topic targeting
--
-- Material-level mastery (get_material_mastery, migration 044) tells a
-- user "you're at 62% on this document" but not which 38% to focus on.
-- Generation now tags each MCQ/flashcard/fill-blank item with a short
-- "topic" label (see generator.py's _TOPIC_TAG_RULE), stored inline in
-- study_sets.items alongside the question itself — no schema change
-- needed there since items is already jsonb.
--
-- get_weak_topics() reads that label back out by index (question_index
-- for question_mastery, card_index for card_reviews — both are stable
-- positions into study_sets.items) and aggregates mastery per topic,
-- returning the weakest first.
--
-- Note: topic labels are only as consistent as the AI's compliance with
-- the "reuse this exact label" instruction *within one generation call*.
-- For documents large enough to trigger batched generation (generator.py's
-- _generate_batched, several parallel calls per document), labels for the
-- same underlying concept can drift slightly across batches since each
-- batch call has no visibility into what labels other concurrent batches
-- picked. HAVING COUNT(*) >= 2 below filters out the most fragmented,
-- single-question "topics" this can produce, but this is a known
-- soft limitation, not a bug — full cross-batch topic consistency would
-- need a non-parallel generation pass and wasn't worth that trade-off here.
--
-- Materials generated before this migration have no "topic" field at
-- all, so they simply return zero rows (not a misleading single "General"
-- bucket) until the user regenerates.
-- ============================================================

CREATE OR REPLACE FUNCTION get_weak_topics(
  p_user_id     UUID,
  p_material_id UUID,
  p_limit       INT DEFAULT 5
)
RETURNS TABLE (
  topic              TEXT,
  total_questions    INT,
  mastered_questions INT,
  mastery_percentage INT
)
LANGUAGE sql
SECURITY DEFINER
STABLE
AS $$
  WITH tagged AS (
    SELECT
      NULLIF(trim(ss.items -> qm.question_index ->> 'topic'), '') AS topic,
      qm.is_mastered AS mastered
    FROM question_mastery qm
    JOIN study_sets ss ON ss.id = qm.study_set_id
    WHERE qm.user_id = p_user_id
      AND ss.material_id = p_material_id

    UNION ALL

    SELECT
      NULLIF(trim(ss.items -> cr.card_index ->> 'topic'), '') AS topic,
      (cr.repetitions >= 2) AS mastered
    FROM card_reviews cr
    JOIN study_sets ss ON ss.id = cr.study_set_id
    WHERE cr.user_id = p_user_id
      AND ss.material_id = p_material_id
  ),
  agg AS (
    SELECT
      topic,
      COUNT(*)::INT                         AS total_questions,
      COUNT(*) FILTER (WHERE mastered)::INT AS mastered_questions
    FROM tagged
    WHERE topic IS NOT NULL
    GROUP BY topic
    HAVING COUNT(*) >= 2   -- single-question "topics" are too noisy to act on
  )
  SELECT
    topic,
    total_questions,
    mastered_questions,
    ROUND((mastered_questions::FLOAT / total_questions) * 100)::INT AS mastery_percentage
  FROM agg
  ORDER BY mastery_percentage ASC, total_questions DESC
  LIMIT p_limit;
$$;
