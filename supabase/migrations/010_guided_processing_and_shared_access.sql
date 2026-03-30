-- ============================================================
-- Migration 010: Guided processing support and shared set access
-- ============================================================

-- Allow summaries to be stored alongside other generated study sets.
ALTER TABLE public.study_sets
  DROP CONSTRAINT IF EXISTS study_sets_type_check;

ALTER TABLE public.study_sets
  ADD CONSTRAINT study_sets_type_check
  CHECK (type IN ('mcq', 'flashcard', 'fill_blank', 'summary'));

-- Backfill existing summaries into study_sets so they can be shared too.
INSERT INTO public.study_sets (material_id, type, items, created_at)
SELECT
  s.material_id,
  'summary',
  jsonb_build_array(jsonb_build_object('content', s.content)),
  s.created_at
FROM public.summaries s
WHERE NOT EXISTS (
  SELECT 1
  FROM public.study_sets ss
  WHERE ss.material_id = s.material_id
    AND ss.type = 'summary'
);

-- Add share metadata so a shared item can be a normal share or a challenge.
ALTER TABLE public.shared_sets
  ADD COLUMN IF NOT EXISTS share_kind TEXT NOT NULL DEFAULT 'share';

ALTER TABLE public.shared_sets
  DROP CONSTRAINT IF EXISTS shared_sets_share_kind_check;

ALTER TABLE public.shared_sets
  ADD CONSTRAINT shared_sets_share_kind_check
  CHECK (share_kind IN ('share', 'challenge'));

-- Recipients need read access to the underlying study_set rows they receive.
DROP POLICY IF EXISTS "Shared participants can read study sets" ON public.study_sets;

CREATE POLICY "Shared participants can read study sets"
  ON public.study_sets FOR SELECT
  USING (
    EXISTS (
      SELECT 1
      FROM public.shared_sets sh
      WHERE sh.study_set_id = study_sets.id
        AND (sh.sender_id = auth.uid() OR sh.recipient_id = auth.uid())
    )
  );
