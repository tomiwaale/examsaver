-- ============================================================
-- Migration 014: Notification System
-- ============================================================
-- 1. Adds last_seen_at to profiles  — used for "we miss you" re-engagement
-- 2. Adds reminder_time to profiles — user's preferred daily reminder time
-- 3. Adds role column to profiles   — 'user' | 'admin' for admin push access
-- 4. Adds admin push policy on device_tokens
-- ============================================================

-- ── 1. last_seen_at ───────────────────────────────────────────────────────────
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS last_seen_at TIMESTAMPTZ;

-- Index for the re-engagement cron query (users inactive for N days)
CREATE INDEX IF NOT EXISTS idx_profiles_last_seen_at
  ON public.profiles (last_seen_at);

-- ── 2. reminder_time ──────────────────────────────────────────────────────────
-- Stored as a time string "HH:MM" in the user's local timezone (device-side)
-- Default: 09:00
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS reminder_time TEXT NOT NULL DEFAULT '09:00';

-- ── 3. role ───────────────────────────────────────────────────────────────────
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS role TEXT NOT NULL DEFAULT 'user'
  CHECK (role IN ('user', 'admin'));

-- ── 4. Admin read access on device_tokens ─────────────────────────────────────
-- Admins need to read all device tokens to send broadcast push notifications.
-- The Edge Function runs with service_role key (bypasses RLS), so this policy
-- is only needed if we ever query tokens from a client-side admin context.
CREATE POLICY IF NOT EXISTS "Admins can read all tokens"
  ON public.device_tokens
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE profiles.id = auth.uid()
        AND profiles.role = 'admin'
    )
  );

-- ── 5. Function: update_last_seen ─────────────────────────────────────────────
-- Call on every app open. Updates last_seen_at to now().
CREATE OR REPLACE FUNCTION public.update_last_seen(p_user_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.profiles
     SET last_seen_at = NOW()
   WHERE id = p_user_id;
END;
$$;
