-- ============================================================
-- Migration 056: Shared question bank
--
-- Every MCQ the generator produces is retained in a cross-user pool so
-- future quizzes can be served from storage instead of the model. This
-- cuts Gemini quota use, removes 503 exposure from the room path, and
-- makes room start instant.
--
-- Deliberately NOT stored here: the `reference` field. That column holds a
-- verbatim quote from the uploader's source document (migration 037). It is
-- useful when you study your own material and meaningless in a room drawn
-- from other people's questions, so it is dropped at ingest rather than
-- pooled across users. Add `reference TEXT` here if you decide otherwise.
-- ============================================================

-- ── 1. Per-user opt-out ──────────────────────────────────────────────────────
-- Questions from a user who has opted out are never ingested. Cheap to honour
-- now, expensive to retrofit once the bank is full.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS question_bank_opt_out BOOLEAN NOT NULL DEFAULT FALSE;

-- ── 2. The bank ──────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.question_bank (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  question           TEXT    NOT NULL,
  options            JSONB   NOT NULL,
  correct_index      INTEGER NOT NULL,
  explanation        TEXT,

  -- Retrieval keys. `topic` is the generator's own 2-4 word concept tag;
  -- `subject` is the normalised (lowercased) subject name of the source
  -- material. subjects.id is per-user, so it cannot be a foreign key here.
  topic              TEXT,
  subject            TEXT,
  difficulty         TEXT    NOT NULL DEFAULT 'basic',

  -- Dedupe key: sha256 of the normalised question text. Computed by the
  -- backend so the normalisation matches the generator's own dedupe rules.
  question_hash      TEXT    NOT NULL UNIQUE,

  -- Provenance. ON DELETE SET NULL keeps the bank intact when a user or
  -- material goes away, while dropping the link back to them.
  source_user_id     UUID REFERENCES public.profiles(id)  ON DELETE SET NULL,
  source_material_id UUID REFERENCES public.materials(id) ON DELETE SET NULL,

  is_shared          BOOLEAN NOT NULL DEFAULT TRUE,
  times_served       INTEGER NOT NULL DEFAULT 0,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_question_bank_topic
  ON public.question_bank (lower(topic)) WHERE is_shared;
CREATE INDEX IF NOT EXISTS idx_question_bank_subject
  ON public.question_bank (subject) WHERE is_shared;
CREATE INDEX IF NOT EXISTS idx_question_bank_source_user
  ON public.question_bank (source_user_id);
CREATE INDEX IF NOT EXISTS idx_question_bank_serve_order
  ON public.question_bank (times_served) WHERE is_shared;

-- ── 3. RLS ───────────────────────────────────────────────────────────────────
-- No policy for regular users: the bank is reached only through the backend's
-- service-role key, which bypasses RLS. Admins may read it for the dashboard,
-- and a user may always see and withdraw their own contributions.
ALTER TABLE public.question_bank ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins can read question_bank" ON public.question_bank;
CREATE POLICY "Admins can read question_bank"
  ON public.question_bank FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = auth.uid() AND p.role = 'admin'
    )
  );

DROP POLICY IF EXISTS "Users can read own contributions" ON public.question_bank;
CREATE POLICY "Users can read own contributions"
  ON public.question_bank FOR SELECT
  USING (source_user_id = auth.uid());

DROP POLICY IF EXISTS "Users can withdraw own contributions" ON public.question_bank;
CREATE POLICY "Users can withdraw own contributions"
  ON public.question_bank FOR DELETE
  USING (source_user_id = auth.uid());

-- ── 4. Draw questions from the bank ──────────────────────────────────────────
-- Filters, in order of preference: exact topic, then subject, then anything.
-- p_exclude_user drops questions the requester contributed — a room host must
-- not be served the questions they already practised.
-- Ordering favours least-served questions, with randomness inside that so the
-- same room twice does not produce the same quiz.
CREATE OR REPLACE FUNCTION public.draw_bank_questions(
  p_count        INTEGER,
  p_topic        TEXT DEFAULT NULL,
  p_subject      TEXT DEFAULT NULL,
  p_difficulty   TEXT DEFAULT NULL,
  p_exclude_user UUID DEFAULT NULL
)
RETURNS TABLE (
  id            UUID,
  question      TEXT,
  options       JSONB,
  correct_index INTEGER,
  explanation   TEXT,
  topic         TEXT
)
LANGUAGE plpgsql
AS $$
#variable_conflict use_column
DECLARE
  v_count INTEGER := LEAST(GREATEST(COALESCE(p_count, 10), 1), 100);
BEGIN
  RETURN QUERY
  WITH picked AS (
    SELECT q.id
    FROM public.question_bank q
    WHERE q.is_shared
      AND (p_exclude_user IS NULL OR q.source_user_id IS DISTINCT FROM p_exclude_user)
      AND (p_difficulty IS NULL OR q.difficulty = p_difficulty)
      -- No keys given draws from the whole bank; otherwise a row qualifies if
      -- it matches any key that was supplied.
      AND (
        (p_topic IS NULL AND p_subject IS NULL)
        OR (p_topic   IS NOT NULL AND lower(q.topic) = lower(p_topic))
        OR (p_subject IS NOT NULL AND q.subject     = lower(p_subject))
      )
    ORDER BY q.times_served ASC, random()
    LIMIT v_count
  ), bumped AS (
    UPDATE public.question_bank q
    SET times_served = q.times_served + 1
    FROM picked
    WHERE q.id = picked.id
    RETURNING q.id, q.question, q.options, q.correct_index, q.explanation, q.topic
  )
  SELECT b.id, b.question, b.options, b.correct_index, b.explanation, b.topic
  FROM bumped b;
END;
$$;

-- ── 5. Bank stats for the admin dashboard ────────────────────────────────────
CREATE OR REPLACE FUNCTION public.question_bank_stats()
RETURNS TABLE (
  total_questions   BIGINT,
  shared_questions  BIGINT,
  distinct_topics   BIGINT,
  distinct_subjects BIGINT,
  contributors      BIGINT,
  total_served      BIGINT,
  added_today       BIGINT,
  added_week        BIGINT
)
LANGUAGE sql
STABLE
AS $$
  SELECT
    COUNT(*)::BIGINT,
    COUNT(*) FILTER (WHERE q.is_shared)::BIGINT,
    COUNT(DISTINCT lower(q.topic))::BIGINT,
    COUNT(DISTINCT q.subject)::BIGINT,
    COUNT(DISTINCT q.source_user_id)::BIGINT,
    COALESCE(SUM(q.times_served), 0)::BIGINT,
    COUNT(*) FILTER (
      WHERE q.created_at >= date_trunc('day', NOW() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC'
    )::BIGINT,
    COUNT(*) FILTER (
      WHERE q.created_at >= date_trunc('week', NOW() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC'
    )::BIGINT
  FROM public.question_bank q;
$$;

-- ── 6. Permissions ───────────────────────────────────────────────────────────
REVOKE ALL ON FUNCTION public.draw_bank_questions(INTEGER, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.question_bank_stats()                                FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.draw_bank_questions(INTEGER, TEXT, TEXT, TEXT, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.question_bank_stats()                                TO authenticated, service_role;
