-- ============================================================
-- Migration 043: Model A — self-serve organisation registration
-- ============================================================
-- Adds two new status values (pending / rejected), two new
-- columns (contact_person, description), and a looser RLS
-- INSERT policy so any authenticated user can submit an
-- application that lands in 'pending' status for admin review.
-- ============================================================

-- 1. Extend the status check constraint to include pending/rejected
ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_status_check;

ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_status_check
    CHECK (status IN ('active', 'suspended', 'archived', 'pending', 'rejected'));

-- 2. New columns for self-serve registration
ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS contact_person TEXT,
  ADD COLUMN IF NOT EXISTS description    TEXT;

-- 3. New default: registrations arrive as 'pending'
ALTER TABLE public.organizations
  ALTER COLUMN status SET DEFAULT 'pending';

-- 4. Update RLS INSERT policy: any authenticated user may insert
--    their own application, but only with status = 'pending'.
--    Platform admins can still insert with any status.
DROP POLICY IF EXISTS "org_insert_admin_only" ON public.organizations;

CREATE POLICY "org_insert_self_register_or_admin"
  ON public.organizations FOR INSERT
  WITH CHECK (
    public.is_platform_admin()
    OR (auth.uid() IS NOT NULL AND status = 'pending' AND created_by = auth.uid())
  );

-- 5. Allow the registrant (created_by) to SELECT their own pending/rejected org
--    so the dashboard layout can inspect status and route them correctly.
DROP POLICY IF EXISTS "org_select_members_or_admin" ON public.organizations;

CREATE POLICY "org_select_members_admin_or_creator"
  ON public.organizations FOR SELECT
  USING (
    public.is_platform_admin()
    OR public.is_org_member(id)
    OR created_by = auth.uid()
  );
