-- ============================================================================
-- Migration 085: Exam date + readiness ("how prepared am I?")
--
-- materials.exam_date has been live since before migrations were the source
-- of truth for schema, so it is (re)declared here idempotently — a fresh
-- environment otherwise has a countdown feature with no column behind it.
--
-- get_exam_readiness() turns the practice signals we already collect into one
-- honest 0-100 answer to "am I ready for this exam?". Four components, each
-- measuring something the others cannot:
--
--   coverage  (25%)  how much of the question pool you have even seen once.
--                    Guards against a 100% "mastery" built on 6 of 200 items.
--   mastery   (40%)  share of the WHOLE pool that is mastered. Note this is a
--                    stricter denominator than get_material_mastery (migration
--                    044), which divides by attempted items — that one answers
--                    "how well am I doing on what I've practised", this one
--                    answers "how much of the exam do I have covered". Both
--                    are wanted; they are deliberately not the same number.
--   retention (20%)  share of mastered items not yet due under SM-2. Mastery
--                    is a latch (044/049) and never decays, so without this a
--                    deck untouched for three months still reads 100% ready.
--   accuracy  (15%)  mean score of the last 5 recorded attempts — the only
--                    component reflecting exam-like whole-quiz performance.
--
-- accuracy is NULL for a user who has only ever used flashcards (no
-- quiz_attempts rows). Rather than scoring that as zero — which would cap
-- flashcard-only users at 85 forever — its weight is dropped and the
-- remaining three are renormalised.
-- ============================================================================

ALTER TABLE public.materials
  ADD COLUMN IF NOT EXISTS exam_date TIMESTAMPTZ;

-- Every read is "my materials that have an exam coming up".
CREATE INDEX IF NOT EXISTS idx_materials_user_exam_date
  ON public.materials (user_id, exam_date)
  WHERE exam_date IS NOT NULL;


-- ---------------------------------------------------------------------------
-- get_exam_readiness
--
-- p_material_id NULL  → every material with an exam_date set (home + hub).
-- p_material_id given → just that material, exam_date set or not (detail).
--
-- SECURITY DEFINER to read past RLS in one pass, so p_user_id is honoured
-- only when auth.uid() is null (the service-role backend); a signed-in caller
-- always resolves to themselves and cannot read another user's readiness.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_exam_readiness(
  p_user_id     UUID,
  p_material_id UUID DEFAULT NULL
)
RETURNS TABLE (
  material_id     UUID,
  exam_date       TIMESTAMPTZ,
  total_items     INT,
  attempted_items INT,
  mastered_items  INT,
  due_items       INT,
  coverage_pct    INT,
  mastery_pct     INT,
  retention_pct   INT,
  accuracy_pct    INT,
  readiness_pct   INT,
  practiced_7d    INT,
  last_studied_at TIMESTAMPTZ
)
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  WITH me AS (
    SELECT COALESCE(auth.uid(), p_user_id) AS uid
  ),
  mats AS (
    SELECT m.id, m.exam_date
      FROM public.materials m
      CROSS JOIN me
     WHERE m.user_id = me.uid
       AND CASE WHEN p_material_id IS NULL
                THEN m.exam_date IS NOT NULL
                ELSE m.id = p_material_id
           END
  ),
  -- question_count is backfilled and maintained (migrations 057/060), but fall
  -- back to the array length so a set written by an older path still counts.
  mat_sets AS (
    SELECT ss.id,
           ss.material_id,
           COALESCE(
             NULLIF(ss.question_count, 0),
             CASE WHEN jsonb_typeof(ss.items) = 'array'
                  THEN jsonb_array_length(ss.items) ELSE 0 END
           ) AS item_count
      FROM public.study_sets ss
      JOIN mats m ON m.id = ss.material_id
     WHERE ss.is_archived = FALSE
  ),
  pool AS (
    SELECT ms.material_id, COALESCE(SUM(ms.item_count), 0)::INT AS total_items
      FROM mat_sets ms
     GROUP BY ms.material_id
  ),
  -- One row per practised item. MCQ/fill-blank and flashcards carry the same
  -- three facts (mastered, when it next decays, when it was last touched), so
  -- they are unioned into a single shape and aggregated once.
  progress AS (
    SELECT ms.material_id,
           qm.is_mastered      AS mastered,
           qm.next_review_at   AS next_review_at,
           qm.last_answered_at AS studied_at
      FROM public.question_mastery qm
      JOIN mat_sets ms ON ms.id = qm.study_set_id
      CROSS JOIN me
     WHERE qm.user_id = me.uid

    UNION ALL

    SELECT ms.material_id,
           (cr.repetitions >= 2) AS mastered,
           cr.next_review_at,
           cr.reviewed_at        AS studied_at
      FROM public.card_reviews cr
      JOIN mat_sets ms ON ms.id = cr.study_set_id
      CROSS JOIN me
     WHERE cr.user_id = me.uid
  ),
  prog AS (
    SELECT pg.material_id,
           COUNT(*)::INT                         AS attempted_items,
           COUNT(*) FILTER (WHERE pg.mastered)::INT AS mastered_items,
           -- NULL next_review_at = answered before SM-2 scheduling shipped;
           -- same "never scheduled -> treat as due" rule migration 049 uses.
           COUNT(*) FILTER (
             WHERE pg.mastered
               AND (pg.next_review_at IS NULL OR pg.next_review_at <= NOW())
           )::INT                                AS due_items,
           COUNT(*) FILTER (
             WHERE pg.studied_at >= NOW() - INTERVAL '7 days'
           )::INT                                AS practiced_7d,
           MAX(pg.studied_at)                    AS last_studied_at
      FROM progress pg
     GROUP BY pg.material_id
  ),
  -- Last 5 attempts per material: enough to smooth one bad run, short enough
  -- that a score from six months ago cannot prop up today's readiness.
  acc AS (
    SELECT ranked.material_id, AVG(ranked.score_pct) AS avg_score
      FROM (
        SELECT ms.material_id,
               qa.score_pct,
               ROW_NUMBER() OVER (
                 PARTITION BY ms.material_id ORDER BY qa.completed_at DESC
               ) AS rn
          FROM public.quiz_attempts qa
          JOIN mat_sets ms ON ms.id = qa.study_set_id
          CROSS JOIN me
         WHERE qa.user_id = me.uid
      ) ranked
     WHERE ranked.rn <= 5
     GROUP BY ranked.material_id
  ),
  parts AS (
    SELECT
      m.id        AS material_id,
      m.exam_date AS exam_date,
      COALESCE(p.total_items, 0) AS total_items,
      -- An item can outlive the pool it was answered from (a set edited down
      -- after practice), so clamp rather than report >100% coverage.
      LEAST(COALESCE(pr.attempted_items, 0), COALESCE(p.total_items, 0)) AS attempted_items,
      LEAST(COALESCE(pr.mastered_items, 0),  COALESCE(p.total_items, 0)) AS mastered_items,
      COALESCE(pr.due_items, 0)    AS due_items,
      COALESCE(pr.practiced_7d, 0) AS practiced_7d,
      pr.last_studied_at           AS last_studied_at,
      CASE WHEN a.avg_score IS NULL THEN NULL
           ELSE GREATEST(0, LEAST(100, ROUND(a.avg_score)::INT))
      END AS accuracy_pct
      FROM mats m
      LEFT JOIN pool p  ON p.material_id  = m.id
      LEFT JOIN prog pr ON pr.material_id = m.id
      LEFT JOIN acc  a  ON a.material_id  = m.id
  ),
  scored AS (
    SELECT
      parts.*,
      CASE WHEN parts.total_items = 0 THEN 0
           ELSE ROUND(parts.attempted_items::NUMERIC / parts.total_items * 100)::INT
      END AS coverage_pct,
      CASE WHEN parts.total_items = 0 THEN 0
           ELSE ROUND(parts.mastered_items::NUMERIC / parts.total_items * 100)::INT
      END AS mastery_pct,
      CASE WHEN parts.mastered_items = 0 THEN 0
           ELSE ROUND(
                  (parts.mastered_items - LEAST(parts.due_items, parts.mastered_items))::NUMERIC
                  / parts.mastered_items * 100
                )::INT
      END AS retention_pct
      FROM parts
  )
  SELECT
    s.material_id,
    s.exam_date,
    s.total_items,
    s.attempted_items,
    s.mastered_items,
    s.due_items,
    s.coverage_pct,
    s.mastery_pct,
    s.retention_pct,
    s.accuracy_pct,
    CASE WHEN s.total_items = 0 THEN 0
         ELSE ROUND(
                ( 0.25 * s.coverage_pct
                + 0.40 * s.mastery_pct
                + 0.20 * s.retention_pct
                + COALESCE(0.15 * s.accuracy_pct, 0) )
                / CASE WHEN s.accuracy_pct IS NULL THEN 0.85 ELSE 1.00 END
              )::INT
    END AS readiness_pct,
    s.practiced_7d,
    s.last_studied_at
  FROM scored s;
$$;
