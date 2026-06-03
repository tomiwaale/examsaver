-- Track per-question mastery for MCQ and Fill-in-the-Blank sessions.
-- A question is mastered once answered correctly on 2+ consecutive attempts.
-- Once mastered, is_mastered is latched to true and never reverts.

CREATE TABLE IF NOT EXISTS question_mastery (
  id                  UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id             UUID        NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  study_set_id        UUID        NOT NULL REFERENCES study_sets(id) ON DELETE CASCADE,
  question_index      INT         NOT NULL,
  consecutive_correct INT         NOT NULL DEFAULT 0,
  is_mastered         BOOLEAN     NOT NULL DEFAULT FALSE,
  last_answered_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, study_set_id, question_index)
);

CREATE INDEX IF NOT EXISTS idx_qm_user_study_set
  ON question_mastery (user_id, study_set_id);

ALTER TABLE question_mastery ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users manage their own mastery"
  ON question_mastery FOR ALL
  USING  (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- ---------------------------------------------------------------------------
-- record_quiz_results
-- Called at the end of each MCQ / fill-blank session with an array of
-- {question_index, is_correct} objects. Increments consecutive_correct on a
-- correct answer, resets it to 0 on wrong, and latches is_mastered once the
-- streak reaches 2.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION record_quiz_results(
  p_user_id      UUID,
  p_study_set_id UUID,
  p_results      JSONB   -- [{question_index: int, is_correct: bool}]
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  r          JSONB;
  is_correct BOOLEAN;
BEGIN
  FOR r IN SELECT * FROM jsonb_array_elements(p_results) LOOP
    is_correct := (r->>'is_correct')::BOOLEAN;

    INSERT INTO question_mastery (
      user_id, study_set_id, question_index,
      consecutive_correct, is_mastered,
      last_answered_at, updated_at
    ) VALUES (
      p_user_id,
      p_study_set_id,
      (r->>'question_index')::INT,
      CASE WHEN is_correct THEN 1 ELSE 0 END,
      FALSE,
      NOW(), NOW()
    )
    ON CONFLICT (user_id, study_set_id, question_index) DO UPDATE
      SET consecutive_correct =
            CASE WHEN is_correct
              THEN question_mastery.consecutive_correct + 1
              ELSE 0
            END,
          -- Latch: once mastered, never goes back to false
          is_mastered = question_mastery.is_mastered OR (
            CASE WHEN is_correct
              THEN question_mastery.consecutive_correct + 1
              ELSE 0
            END >= 2
          ),
          last_answered_at = NOW(),
          updated_at       = NOW();
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- get_material_mastery
-- Returns overall mastery percentage (0-100) for one material.
-- Combines MCQ/fill-blank rows (question_mastery) and flashcard rows
-- (card_reviews where repetitions >= 2, matching the "2+ correct in a row"
-- definition used by the SM-2 implementation).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION get_material_mastery(
  p_user_id     UUID,
  p_material_id UUID
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  total_q     INT; mastered_q  INT;
  total_fc    INT; mastered_fc INT;
  grand_total INT; grand_mastered INT;
BEGIN
  SELECT COUNT(*)::INT,
         COUNT(*) FILTER (WHERE qm.is_mastered)::INT
    INTO total_q, mastered_q
    FROM question_mastery qm
    JOIN study_sets ss ON ss.id = qm.study_set_id
   WHERE qm.user_id     = p_user_id
     AND ss.material_id = p_material_id;

  SELECT COUNT(*)::INT,
         COUNT(*) FILTER (WHERE cr.repetitions >= 2)::INT
    INTO total_fc, mastered_fc
    FROM card_reviews cr
    JOIN study_sets ss ON ss.id = cr.study_set_id
   WHERE cr.user_id     = p_user_id
     AND ss.material_id = p_material_id;

  grand_total    := COALESCE(total_q, 0)   + COALESCE(total_fc, 0);
  grand_mastered := COALESCE(mastered_q, 0) + COALESCE(mastered_fc, 0);

  IF grand_total = 0 THEN RETURN 0; END IF;
  RETURN ROUND((grand_mastered::FLOAT / grand_total) * 100)::INT;
END;
$$;

-- ---------------------------------------------------------------------------
-- get_all_materials_mastery
-- Batch version for the materials list screen — one query for all materials.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION get_all_materials_mastery(p_user_id UUID)
RETURNS TABLE (material_id UUID, mastery_percentage INT)
LANGUAGE sql
SECURITY DEFINER
AS $$
  WITH mcq_agg AS (
    SELECT ss.material_id,
           COUNT(*)::INT                                AS total,
           COUNT(*) FILTER (WHERE qm.is_mastered)::INT AS mastered
      FROM question_mastery qm
      JOIN study_sets ss ON ss.id = qm.study_set_id
     WHERE qm.user_id = p_user_id
     GROUP BY ss.material_id
  ),
  fc_agg AS (
    SELECT ss.material_id,
           COUNT(*)::INT                                     AS total,
           COUNT(*) FILTER (WHERE cr.repetitions >= 2)::INT AS mastered
      FROM card_reviews cr
      JOIN study_sets ss ON ss.id = cr.study_set_id
     WHERE cr.user_id = p_user_id
     GROUP BY ss.material_id
  ),
  combined AS (
    SELECT COALESCE(m.material_id, f.material_id)            AS material_id,
           COALESCE(m.total, 0)    + COALESCE(f.total, 0)    AS total,
           COALESCE(m.mastered, 0) + COALESCE(f.mastered, 0) AS mastered
      FROM mcq_agg m
      FULL JOIN fc_agg f USING (material_id)
  )
  SELECT c.material_id,
         CASE WHEN c.total = 0 THEN 0
              ELSE ROUND((c.mastered::FLOAT / c.total) * 100)::INT
         END AS mastery_percentage
    FROM combined c;
$$;
