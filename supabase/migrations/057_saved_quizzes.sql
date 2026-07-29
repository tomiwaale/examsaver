-- ============================================================================
-- Migration 057: Saved quizzes + attempt history
--
-- Before this migration a material had exactly ONE study_set per type, and
-- `_upsert_study_set` overwrote `items` on every regeneration — so generating
-- a fresh quiz silently destroyed the previous one. There was also no record
-- of how a user scored on a quiz, only per-question mastery.
--
-- After this migration:
--   * Every mcq / fill_blank generation inserts a NEW study_sets row, so the
--     user builds a library they can browse and redo. flashcard and summary
--     keep single-row semantics (see note at the bottom).
--   * Each completed run is recorded in quiz_attempts, giving score history.
-- ============================================================================

-- ── Study set metadata ──────────────────────────────────────────────────────
-- Needed so a saved quiz can be listed and told apart from its siblings
-- without loading the whole `items` payload.

ALTER TABLE public.study_sets
  ADD COLUMN IF NOT EXISTS title          TEXT,
  ADD COLUMN IF NOT EXISTS difficulty     TEXT    NOT NULL DEFAULT 'basic',
  ADD COLUMN IF NOT EXISTS usmle_mode     BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS question_count INT     NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS is_archived    BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS updated_at     TIMESTAMPTZ NOT NULL DEFAULT NOW();

ALTER TABLE public.study_sets
  DROP CONSTRAINT IF EXISTS study_sets_difficulty_check;

ALTER TABLE public.study_sets
  ADD CONSTRAINT study_sets_difficulty_check
  CHECK (difficulty IN ('basic', 'easy', 'medium', 'hard'));

-- Backfill metadata for sets that predate this migration.
UPDATE public.study_sets
   SET question_count = COALESCE(jsonb_array_length(items), 0)
 WHERE question_count = 0
   AND jsonb_typeof(items) = 'array';

UPDATE public.study_sets ss
   SET title = COALESCE(NULLIF(TRIM(m.title), ''), 'Untitled')
  FROM public.materials m
 WHERE m.id = ss.material_id
   AND ss.title IS NULL;

-- The hot path is "newest set of this type for this material" and
-- "all quizzes for this material, newest first".
CREATE INDEX IF NOT EXISTS idx_study_sets_material_type_created
  ON public.study_sets (material_id, type, created_at DESC);

-- ── Attempt history ─────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.quiz_attempts (
  id               UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          UUID        NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  study_set_id     UUID        NOT NULL REFERENCES public.study_sets(id) ON DELETE CASCADE,
  attempt_number   INT         NOT NULL,
  total_questions  INT         NOT NULL CHECK (total_questions > 0),
  correct_count    INT         NOT NULL CHECK (correct_count >= 0),
  score_pct        NUMERIC(5,2) NOT NULL,
  duration_seconds INT,
  -- [{question_index, is_correct}] — enough to rebuild a per-question review
  -- of any past attempt without re-storing the questions themselves.
  answers          JSONB       NOT NULL DEFAULT '[]',
  completed_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, study_set_id, attempt_number)
);

CREATE INDEX IF NOT EXISTS idx_quiz_attempts_user_set
  ON public.quiz_attempts (user_id, study_set_id, attempt_number DESC);

CREATE INDEX IF NOT EXISTS idx_quiz_attempts_user_completed
  ON public.quiz_attempts (user_id, completed_at DESC);

ALTER TABLE public.quiz_attempts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage their own quiz attempts" ON public.quiz_attempts;
CREATE POLICY "Users manage their own quiz attempts"
  ON public.quiz_attempts FOR ALL
  USING      (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- ---------------------------------------------------------------------------
-- record_quiz_attempt
-- Appends one attempt and returns it. attempt_number is derived server-side
-- under a row lock on the study set so two devices finishing the same quiz
-- can't collide on the UNIQUE (user_id, study_set_id, attempt_number).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION record_quiz_attempt(
  p_user_id          UUID,
  p_study_set_id     UUID,
  p_total_questions  INT,
  p_correct_count    INT,
  p_duration_seconds INT   DEFAULT NULL,
  p_answers          JSONB DEFAULT '[]'
)
RETURNS public.quiz_attempts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_owner_id  UUID;
  v_user_id   UUID;
  v_next      INT;
  v_attempt   public.quiz_attempts;
BEGIN
  -- An end user can only ever record an attempt as themselves; p_user_id is
  -- honoured only for the service-role backend, where auth.uid() is null.
  v_user_id := COALESCE(auth.uid(), p_user_id);

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF p_total_questions IS NULL OR p_total_questions <= 0 THEN
    RAISE EXCEPTION 'total_questions must be positive';
  END IF;

  -- Ownership check: the study set must belong to one of the caller's
  -- materials. Locking the study_sets row serialises concurrent attempts on
  -- the same quiz, so attempt_number can't collide across devices.
  SELECT m.user_id INTO v_owner_id
    FROM public.study_sets ss
    JOIN public.materials m ON m.id = ss.material_id
   WHERE ss.id = p_study_set_id
     FOR UPDATE OF ss;

  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Study set not found';
  END IF;
  IF v_owner_id <> v_user_id THEN
    RAISE EXCEPTION 'Access denied';
  END IF;

  SELECT COALESCE(MAX(attempt_number), 0) + 1 INTO v_next
    FROM public.quiz_attempts
   WHERE user_id = v_user_id AND study_set_id = p_study_set_id;

  INSERT INTO public.quiz_attempts (
    user_id, study_set_id, attempt_number,
    total_questions, correct_count, score_pct,
    duration_seconds, answers
  ) VALUES (
    v_user_id, p_study_set_id, v_next,
    p_total_questions,
    LEAST(p_correct_count, p_total_questions),
    ROUND((LEAST(p_correct_count, p_total_questions)::NUMERIC / p_total_questions) * 100, 2),
    p_duration_seconds,
    COALESCE(p_answers, '[]'::JSONB)
  )
  RETURNING * INTO v_attempt;

  RETURN v_attempt;
END;
$$;

-- ---------------------------------------------------------------------------
-- get_saved_quizzes
-- One query for the library screen: every quiz the user has generated, with
-- its material title and attempt aggregates. p_material_id narrows it to the
-- per-material section on the material detail screen.
--
-- Only mcq and fill_blank are returned — those are the redoable "quizzes".
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION get_saved_quizzes(
  p_user_id     UUID,
  p_material_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id                UUID,
  material_id       UUID,
  material_title    TEXT,
  type              TEXT,
  title             TEXT,
  difficulty        TEXT,
  usmle_mode        BOOLEAN,
  question_count    INT,
  created_at        TIMESTAMPTZ,
  attempt_count     INT,
  best_score_pct    NUMERIC,
  last_score_pct    NUMERIC,
  last_attempted_at TIMESTAMPTZ
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    ss.id,
    ss.material_id,
    m.title AS material_title,
    ss.type,
    COALESCE(NULLIF(TRIM(ss.title), ''), m.title) AS title,
    ss.difficulty,
    ss.usmle_mode,
    ss.question_count,
    ss.created_at,
    COALESCE(a.attempt_count, 0)::INT AS attempt_count,
    a.best_score_pct,
    a.last_score_pct,
    a.last_attempted_at
  FROM public.study_sets ss
  JOIN public.materials m ON m.id = ss.material_id
  LEFT JOIN LATERAL (
    SELECT COUNT(*)                                   AS attempt_count,
           MAX(qa.score_pct)                          AS best_score_pct,
           MAX(qa.completed_at)                       AS last_attempted_at,
           (ARRAY_AGG(qa.score_pct ORDER BY qa.completed_at DESC))[1]
                                                      AS last_score_pct
      FROM public.quiz_attempts qa
     WHERE qa.study_set_id = ss.id
       AND qa.user_id      = COALESCE(auth.uid(), p_user_id)
  ) a ON TRUE
  -- As above: an end user always reads their own library. p_user_id applies
  -- only to service-role calls, where auth.uid() is null.
  WHERE m.user_id      = COALESCE(auth.uid(), p_user_id)
    AND ss.type        IN ('mcq', 'fill_blank')
    AND ss.is_archived = FALSE
    AND (p_material_id IS NULL OR ss.material_id = p_material_id)
  ORDER BY COALESCE(a.last_attempted_at, ss.created_at) DESC;
$$;

-- ── Function grants ─────────────────────────────────────────────────────────
-- Both functions fall back to p_user_id when auth.uid() is null, which is what
-- lets the service-role backend act for a user. Anonymous callers must
-- therefore never reach them, or they could read any user's library by
-- guessing an id.

REVOKE ALL ON FUNCTION get_saved_quizzes(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION get_saved_quizzes(UUID, UUID)
  TO authenticated, service_role;

REVOKE ALL ON FUNCTION record_quiz_attempt(UUID, UUID, INT, INT, INT, JSONB)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION record_quiz_attempt(UUID, UUID, INT, INT, INT, JSONB)
  TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- NOTE on flashcard / summary sets
-- These deliberately keep one-row-per-material semantics:
--   * card_reviews (SM-2 state) is keyed by study_set_id + card_id, so a new
--     set per generation would orphan every card's review schedule and reset
--     the user's forgetting curve.
--   * A summary is not a quiz — there is nothing to redo.
-- ---------------------------------------------------------------------------
