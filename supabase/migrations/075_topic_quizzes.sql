-- ============================================================================
-- Migration 075: Topic quizzes + concept explainer
--
-- Lets a user type a topic and get a quiz without uploading anything. The
-- generated quiz is a real material + study_set, so every existing feature
-- (saved quizzes, SRS re-review, chat, challenges, sharing) works on it for
-- free — no parallel storage path.
--
-- Uploads are the paywall, so topic quizzes get their own monthly quota:
-- without one, a free user could route around the 3-upload cap forever and
-- burn uncapped Gemini spend. The concept explainer piggybacks on the
-- existing daily chat quota for the same reason.
-- ============================================================================

-- ── Where a material came from ──────────────────────────────────────────────
-- 'upload' covers files, pasted text and voice notes: everything that existed
-- before this migration, hence the default.

ALTER TABLE public.materials
  ADD COLUMN IF NOT EXISTS source TEXT NOT NULL DEFAULT 'upload';

ALTER TABLE public.materials
  DROP CONSTRAINT IF EXISTS materials_source_check;

ALTER TABLE public.materials
  ADD CONSTRAINT materials_source_check
  CHECK (source IN ('upload', 'topic'));

-- The materials list splits uploads from topics, and topic quizzes are
-- counted per user per month.
CREATE INDEX IF NOT EXISTS idx_materials_user_source_created
  ON public.materials (user_id, source, created_at DESC);


-- ── Quota plumbing ──────────────────────────────────────────────────────────

ALTER TABLE public.usage_tracking
  ADD COLUMN IF NOT EXISTS topic_quizzes_used INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.subscription_plans
  ADD COLUMN IF NOT EXISTS topic_quizzes_per_month INTEGER NOT NULL DEFAULT 5;

-- Generous enough to hook a new user on their first session, tight enough
-- that anyone studying seriously still hits the upload path. -1 = unlimited.
UPDATE public.subscription_plans SET topic_quizzes_per_month =  5 WHERE id = 'free';
UPDATE public.subscription_plans SET topic_quizzes_per_month = 30 WHERE id = 'standard';
UPDATE public.subscription_plans SET topic_quizzes_per_month = -1 WHERE id = 'premium';


-- Mirrors increment_upload_count / increment_chat_count.
CREATE OR REPLACE FUNCTION public.increment_topic_quiz_count(p_user_id UUID)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_month     DATE := DATE_TRUNC('month', NOW())::DATE;
  v_new_count INTEGER;
BEGIN
  INSERT INTO public.usage_tracking (user_id, month, topic_quizzes_used)
  VALUES (p_user_id, v_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    topic_quizzes_used = public.usage_tracking.topic_quizzes_used + 1,
    updated_at         = NOW()
  RETURNING topic_quizzes_used INTO v_new_count;

  RETURN v_new_count;
END;
$$;


-- ── Cross-material similarity search ────────────────────────────────────────
-- match_document_chunks answers "what does THIS document say about X". A topic
-- quiz has no document yet, so it asks the wider question: "does anything the
-- user has uploaded cover X?" A hit means we can ground generation in their
-- own syllabus instead of general knowledge.
--
-- min_similarity matters more here than in per-document search: with no
-- material filter, the nearest chunk across the whole library is always
-- *something*, and grounding a quiz on an unrelated lecture is worse than
-- honestly falling back to general knowledge.

CREATE OR REPLACE FUNCTION public.match_user_chunks(
  -- 768, not 1536: migration 021 moved embeddings to gemini-embedding-001.
  query_embedding  vector(768),
  match_count      int,
  filter_user_id   uuid,
  min_similarity   float DEFAULT 0.55
)
RETURNS TABLE (
  content        text,
  material_id    uuid,
  material_title text,
  similarity     float
)
LANGUAGE sql STABLE
AS $$
  SELECT
    de.content,
    de.material_id,
    m.title AS material_title,
    1 - (de.embedding <=> query_embedding) AS similarity
  FROM public.document_embeddings de
  JOIN public.materials m ON m.id = de.material_id
  WHERE m.user_id = filter_user_id
    AND m.status = 'ready'
    AND 1 - (de.embedding <=> query_embedding) >= min_similarity
  ORDER BY de.embedding <=> query_embedding
  LIMIT match_count;
$$;
