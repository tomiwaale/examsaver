-- ============================================================================
-- Migration 059: Pause and resume a quiz mid-attempt
--
-- Session answers previously lived only in widget memory — closing the app at
-- question 7 of 20 threw those answers away. Drafts persist the in-progress
-- state after every answer, so reopening the quiz offers "Resume from
-- question 8?".
--
-- One draft per (user, quiz): starting over or finishing deletes it. Drafts
-- older than 7 days are treated as abandoned and ignored (client enforces on
-- load; a weekly cleanup below stops dead rows accumulating).
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.quiz_attempt_drafts (
  id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         UUID        NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  study_set_id    UUID        NOT NULL REFERENCES public.study_sets(id) ON DELETE CASCADE,
  set_type        TEXT        NOT NULL CHECK (set_type IN ('mcq', 'fill_blank')),
  -- Next question the user will face on resume (0-based).
  current_index   INT         NOT NULL DEFAULT 0 CHECK (current_index >= 0),
  total_questions INT         NOT NULL CHECK (total_questions > 0),
  -- Per-type answer state:
  --   mcq:        {"answers": [0, 2, null, ...]}  (selected option per question)
  --   fill_blank: {"correct": [true, false, ...]} (graded flags per question)
  state           JSONB       NOT NULL DEFAULT '{}',
  -- Active seconds accumulated across paused chunks — resuming continues the
  -- clock rather than restarting it, so duration_seconds stays honest.
  elapsed_seconds INT         NOT NULL DEFAULT 0 CHECK (elapsed_seconds >= 0),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, study_set_id)
);

ALTER TABLE public.quiz_attempt_drafts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage their own quiz drafts" ON public.quiz_attempt_drafts;
CREATE POLICY "Users manage their own quiz drafts"
  ON public.quiz_attempt_drafts FOR ALL
  USING      (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- ---------------------------------------------------------------------------
-- get_saved_quizzes v2 — now also reports any in-progress draft so the
-- library can badge "In progress · Q8 of 20". Return type changed, so the
-- 057 version must be dropped first (CREATE OR REPLACE can't alter OUT cols).
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS get_saved_quizzes(UUID, UUID);

CREATE FUNCTION get_saved_quizzes(
  p_user_id     UUID,
  p_material_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id                 UUID,
  material_id        UUID,
  material_title     TEXT,
  type               TEXT,
  title              TEXT,
  difficulty         TEXT,
  usmle_mode         BOOLEAN,
  question_count     INT,
  created_at         TIMESTAMPTZ,
  attempt_count      INT,
  best_score_pct     NUMERIC,
  last_score_pct     NUMERIC,
  last_attempted_at  TIMESTAMPTZ,
  draft_question_index INT,
  draft_updated_at   TIMESTAMPTZ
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
    a.last_attempted_at,
    d.current_index    AS draft_question_index,
    d.updated_at       AS draft_updated_at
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
  LEFT JOIN public.quiz_attempt_drafts d
    ON  d.study_set_id = ss.id
    AND d.user_id      = COALESCE(auth.uid(), p_user_id)
    -- Stale drafts are abandoned attempts, not badges.
    AND d.updated_at   > NOW() - INTERVAL '7 days'
  -- As in 057: an end user always reads their own library; p_user_id applies
  -- only to service-role calls, where auth.uid() is null.
  WHERE m.user_id      = COALESCE(auth.uid(), p_user_id)
    AND ss.type        IN ('mcq', 'fill_blank')
    AND ss.is_archived = FALSE
    AND (p_material_id IS NULL OR ss.material_id = p_material_id)
  ORDER BY COALESCE(a.last_attempted_at, ss.created_at) DESC;
$$;

REVOKE ALL ON FUNCTION get_saved_quizzes(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION get_saved_quizzes(UUID, UUID)
  TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Weekly cleanup of abandoned drafts, piggybacking on pg_cron (already used
-- by 031/047/048). Runs Mondays 04:00 UTC; drops drafts idle for 7+ days.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule('cleanup-quiz-drafts')
      WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-quiz-drafts');
    PERFORM cron.schedule(
      'cleanup-quiz-drafts',
      '0 4 * * 1',
      $job$ DELETE FROM public.quiz_attempt_drafts
             WHERE updated_at < NOW() - INTERVAL '7 days' $job$
    );
  END IF;
END;
$$;
