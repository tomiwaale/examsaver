-- ============================================================
-- Migration 002: Admin role + ai_logs table
-- Run this in Supabase SQL Editor after 001_initial_schema.sql
-- ============================================================

-- 1. Add role column to profiles
ALTER TABLE profiles
  ADD COLUMN IF NOT EXISTS role TEXT NOT NULL DEFAULT 'user'
    CHECK (role IN ('user', 'admin'));

-- 2. Add ban fields to profiles
ALTER TABLE profiles
  ADD COLUMN IF NOT EXISTS is_banned BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE profiles
  ADD COLUMN IF NOT EXISTS ban_reason TEXT;

-- 3. Add flagged_reason to materials (if not already present)
ALTER TABLE materials
  ADD COLUMN IF NOT EXISTS flagged_reason TEXT;

-- 4. Create ai_logs table for tracking OpenAI API calls
CREATE TABLE IF NOT EXISTS ai_logs (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       UUID REFERENCES profiles(id) ON DELETE SET NULL,
  material_id   UUID REFERENCES materials(id) ON DELETE SET NULL,
  action_type   TEXT NOT NULL CHECK (
    action_type IN ('mcq', 'flashcard', 'fill_blank', 'summary', 'chat', 'embed')
  ),
  model         TEXT NOT NULL DEFAULT 'gpt-4o',
  tokens_used   INTEGER NOT NULL DEFAULT 0,
  cost_usd      NUMERIC(10, 6) NOT NULL DEFAULT 0,
  duration_ms   INTEGER,
  error         TEXT,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. RLS for ai_logs
ALTER TABLE ai_logs ENABLE ROW LEVEL SECURITY;

-- Admins can read all logs
CREATE POLICY "Admins can read all ai_logs"
  ON ai_logs FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE profiles.id = auth.uid()
        AND profiles.role = 'admin'
    )
  );

-- Service role can insert (backend only)
CREATE POLICY "Service role can insert ai_logs"
  ON ai_logs FOR INSERT
  WITH CHECK (true); -- enforced via service key, not user key

-- 6. RLS policy for admins to read all profiles
CREATE POLICY "Admins can read all profiles"
  ON profiles FOR SELECT
  USING (
    auth.uid() = id
    OR EXISTS (
      SELECT 1 FROM profiles AS p
      WHERE p.id = auth.uid()
        AND p.role = 'admin'
    )
  );

-- 7. RLS: Admins can update any profile (for ban/role changes)
CREATE POLICY "Admins can update any profile"
  ON profiles FOR UPDATE
  USING (
    auth.uid() = id
    OR EXISTS (
      SELECT 1 FROM profiles AS p
      WHERE p.id = auth.uid()
        AND p.role = 'admin'
    )
  );

-- 8. RLS: Admins can read all materials
CREATE POLICY "Admins can read all materials"
  ON materials FOR SELECT
  USING (
    auth.uid() = user_id
    OR EXISTS (
      SELECT 1 FROM profiles
      WHERE profiles.id = auth.uid()
        AND profiles.role = 'admin'
    )
  );

-- 9. RLS: Admins can update and delete any material
CREATE POLICY "Admins can update any material"
  ON materials FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE profiles.id = auth.uid()
        AND profiles.role = 'admin'
    )
  );

CREATE POLICY "Admins can delete any material"
  ON materials FOR DELETE
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE profiles.id = auth.uid()
        AND profiles.role = 'admin'
    )
  );

-- 10. Promote your first admin (replace with your actual user email)
-- UPDATE profiles
-- SET role = 'admin'
-- WHERE id = (
--   SELECT id FROM auth.users WHERE email = 'your-admin@email.com'
-- );

-- 11. Helper index
CREATE INDEX IF NOT EXISTS idx_ai_logs_created_at ON ai_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_logs_action_type ON ai_logs (action_type);
CREATE INDEX IF NOT EXISTS idx_profiles_role ON profiles (role);
