-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 004 — Push Notifications
-- • device_tokens      : stores FCM/APNs tokens per user device
-- • notification_preferences : stored as jsonb on profiles
-- ─────────────────────────────────────────────────────────────────────────────

-- Device tokens table
CREATE TABLE IF NOT EXISTS public.device_tokens (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid        NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  token       text        NOT NULL,
  platform    text        NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, token)
);

ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;

-- Users can only manage their own tokens
CREATE POLICY "Users manage own tokens"
  ON public.device_tokens
  FOR ALL
  USING  (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- Updated_at trigger
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

CREATE TRIGGER device_tokens_updated_at
  BEFORE UPDATE ON public.device_tokens
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- ─── Notification preferences on profiles ────────────────────────────────────
-- Stored as jsonb so new preference keys can be added without schema changes.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS notification_preferences jsonb NOT NULL DEFAULT '{
    "push_enabled":    true,
    "daily_reminder":  true,
    "streak_alerts":   true,
    "friend_activity": false
  }'::jsonb;

-- Helper index for queries that filter by preference
CREATE INDEX IF NOT EXISTS idx_profiles_notif_prefs
  ON public.profiles USING gin (notification_preferences);
