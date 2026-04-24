-- ============================================================
-- Migration 039: Organizations (institution competition hosts)
-- Model B: invite-only orgs, created by platform admin
-- ============================================================

-- 1. Organizations table
CREATE TABLE public.organizations (
  id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  slug                   TEXT UNIQUE NOT NULL CHECK (slug ~ '^[a-z0-9-]{3,40}$'),
  name                   TEXT NOT NULL,
  type                   TEXT NOT NULL CHECK (type IN (
                           'university_association', 'department', 'faculty',
                           'secondary_school', 'tutorial_center', 'other'
                         )),
  affiliated_institution TEXT,
  logo_url               TEXT,
  contact_email          TEXT NOT NULL,
  status                 TEXT NOT NULL DEFAULT 'active'
                           CHECK (status IN ('active', 'suspended', 'archived')),
  created_by             UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at             TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_organizations_status     ON public.organizations (status);
CREATE INDEX idx_organizations_created_at ON public.organizations (created_at DESC);
CREATE INDEX idx_organizations_slug       ON public.organizations (slug);

-- 2. Organization members table
CREATE TABLE public.organization_members (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id      UUID NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id     UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role        TEXT NOT NULL CHECK (role IN ('owner', 'editor', 'viewer')),
  invited_by  UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  invited_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  accepted_at TIMESTAMPTZ,
  UNIQUE (org_id, user_id)
);

CREATE INDEX idx_org_members_user_id ON public.organization_members (user_id);
CREATE INDEX idx_org_members_org_id  ON public.organization_members (org_id);

-- 3. Helper: is the caller a platform admin?
CREATE OR REPLACE FUNCTION public.is_platform_admin()
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND role = 'admin'
  );
$$;

-- 4. Helper: is the caller a member of this org?
CREATE OR REPLACE FUNCTION public.is_org_member(_org_id UUID)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organization_members
    WHERE org_id = _org_id AND user_id = auth.uid()
  );
$$;

-- 5. Helper: does the caller have at least the given role in this org?
CREATE OR REPLACE FUNCTION public.has_org_role(_org_id UUID, _min_role TEXT)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organization_members
    WHERE org_id = _org_id
      AND user_id = auth.uid()
      AND CASE _min_role
            WHEN 'viewer' THEN role IN ('viewer', 'editor', 'owner')
            WHEN 'editor' THEN role IN ('editor', 'owner')
            WHEN 'owner'  THEN role = 'owner'
          END
  );
$$;

-- 6. RLS: organizations
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;

CREATE POLICY "org_select_members_or_admin"
  ON public.organizations FOR SELECT
  USING (
    public.is_platform_admin()
    OR public.is_org_member(id)
  );

CREATE POLICY "org_insert_admin_only"
  ON public.organizations FOR INSERT
  WITH CHECK (public.is_platform_admin());

CREATE POLICY "org_update_admin_or_owner"
  ON public.organizations FOR UPDATE
  USING (public.is_platform_admin() OR public.has_org_role(id, 'owner'))
  WITH CHECK (public.is_platform_admin() OR public.has_org_role(id, 'owner'));

CREATE POLICY "org_delete_admin_only"
  ON public.organizations FOR DELETE
  USING (public.is_platform_admin());

-- 7. RLS: organization_members
ALTER TABLE public.organization_members ENABLE ROW LEVEL SECURITY;

CREATE POLICY "member_select"
  ON public.organization_members FOR SELECT
  USING (
    public.is_platform_admin()
    OR user_id = auth.uid()
    OR public.is_org_member(org_id)
  );

CREATE POLICY "member_insert_admin_or_owner"
  ON public.organization_members FOR INSERT
  WITH CHECK (
    public.is_platform_admin()
    OR public.has_org_role(org_id, 'owner')
  );

CREATE POLICY "member_update_admin_or_owner"
  ON public.organization_members FOR UPDATE
  USING (public.is_platform_admin() OR public.has_org_role(org_id, 'owner'));

CREATE POLICY "member_delete_admin_or_owner_or_self"
  ON public.organization_members FOR DELETE
  USING (
    public.is_platform_admin()
    OR public.has_org_role(org_id, 'owner')
    OR user_id = auth.uid()
  );

-- 8. Auto-update updated_at
CREATE OR REPLACE FUNCTION public.touch_organizations_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

CREATE TRIGGER organizations_updated_at
  BEFORE UPDATE ON public.organizations
  FOR EACH ROW EXECUTE FUNCTION public.touch_organizations_updated_at();
