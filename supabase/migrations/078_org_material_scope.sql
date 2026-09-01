-- ============================================================
-- Migration 078: Org-scoped materials
--
-- Lets an organization's editors/owners upload a document that
-- feeds AI question generation for a competition, reusing the
-- personal `materials` table rather than a parallel one. Org
-- documents never populate document_embeddings/study_sets/
-- summaries/chat_history, so those tables need no RLS changes.
-- ============================================================

ALTER TABLE public.materials
  ADD COLUMN IF NOT EXISTS org_id UUID REFERENCES public.organizations(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS idx_materials_org_id ON public.materials (org_id);

-- Additive policy — the existing "Users can manage own materials" policy
-- (001_initial_schema.sql) is untouched; this just adds a second permissive
-- path for org-owned rows, mirroring has_org_role()'s viewer<editor<owner
-- order from 039_organizations.sql.
CREATE POLICY "org_editors_manage_org_materials" ON public.materials
  USING (org_id IS NOT NULL AND public.has_org_role(org_id, 'editor'))
  WITH CHECK (org_id IS NOT NULL AND public.has_org_role(org_id, 'editor'));
