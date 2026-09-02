-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 074 — Admin audit log
--
-- Records privileged actions taken from the admin dashboard. Introduced for
-- account deletion, which is irreversible and needs a trail that outlives the
-- account it removed.
--
-- Note: target_user_id is deliberately NOT a foreign key to profiles. Deleting
-- a user cascades from auth.users, and an FK here would null out (or remove)
-- the very row that records the deletion.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.admin_audit_log (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_id       UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  admin_email    TEXT,
  action         TEXT NOT NULL,
  target_user_id UUID,
  target_email   TEXT,
  metadata       JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS admin_audit_log_created_at_idx
  ON public.admin_audit_log (created_at DESC);

CREATE INDEX IF NOT EXISTS admin_audit_log_target_user_id_idx
  ON public.admin_audit_log (target_user_id);

ALTER TABLE public.admin_audit_log ENABLE ROW LEVEL SECURITY;

-- Admins read the trail. Writes happen with the service-role key, which
-- bypasses RLS, so no INSERT policy is granted to end users.
DROP POLICY IF EXISTS "Admins can read admin_audit_log" ON public.admin_audit_log;
CREATE POLICY "Admins can read admin_audit_log"
  ON public.admin_audit_log FOR SELECT
  USING (public.is_admin());
