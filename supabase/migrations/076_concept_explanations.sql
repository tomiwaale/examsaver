-- ============================================================================
-- Migration 076: Cache and save concept explanations
--
-- /generate/explain regenerated from scratch on every tap, so re-reading an
-- explanation, or hitting the same missed question again on a quiz retake —
-- which the product actively encourages — burned a fresh Gemini call and a
-- chat quota unit each time.
--
-- Every explanation is now stored and reused. `is_saved` is separate on
-- purpose: caching is automatic and invisible (it exists to stop paying twice
-- for the same answer), while saving is the user pinning something to a
-- library they can come back to.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.concept_explanations (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,

  -- The concept as the user asked it, kept verbatim for display. This is
  -- often a whole exam question, not a term — the "Explain this" chip sends
  -- the question it was attached to.
  concept     TEXT NOT NULL,

  -- sha256 of the normalised concept (lowercased, whitespace collapsed,
  -- trailing punctuation stripped). Hashed rather than indexed directly
  -- because a concept runs to 1500 characters, and normalised so that
  -- "The Krebs cycle" and "krebs cycle?" share one cached answer.
  concept_key TEXT NOT NULL,

  -- Which material the explanation was grounded in, when it was grounded.
  -- SET NULL rather than CASCADE: losing the source document doesn't make the
  -- explanation wrong, it just makes it unattributed.
  material_id UUID REFERENCES public.materials(id) ON DELETE SET NULL,

  explanation TEXT    NOT NULL,
  grounded    BOOLEAN NOT NULL DEFAULT FALSE,
  sources     JSONB   NOT NULL DEFAULT '[]'::jsonb,

  is_saved    BOOLEAN NOT NULL DEFAULT FALSE,
  -- How often it was served from cache. Doubles as the "what do my users keep
  -- coming back to" signal, and as evidence of what this migration saved.
  view_count  INTEGER NOT NULL DEFAULT 1,

  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  -- The cache lookup, and what makes a second request for the same concept
  -- free. Deliberately not keyed on material_id: scoping only affects which
  -- chunks were retrieved, and fragmenting the cache per material would mean
  -- paying again for an answer we already have.
  UNIQUE (user_id, concept_key)
);

-- The saved-explanations library: newest first, saved only.
CREATE INDEX IF NOT EXISTS idx_concept_explanations_saved
  ON public.concept_explanations (user_id, is_saved, updated_at DESC);

ALTER TABLE public.concept_explanations ENABLE ROW LEVEL SECURITY;

-- The app reads the library and toggles is_saved directly through RLS; only
-- generation goes through the backend, which uses the service-role key.
DROP POLICY IF EXISTS "Users can manage own explanations" ON public.concept_explanations;
CREATE POLICY "Users can manage own explanations"
  ON public.concept_explanations FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP TRIGGER IF EXISTS trg_concept_explanations_updated_at ON public.concept_explanations;
CREATE TRIGGER trg_concept_explanations_updated_at
  BEFORE UPDATE ON public.concept_explanations
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();
