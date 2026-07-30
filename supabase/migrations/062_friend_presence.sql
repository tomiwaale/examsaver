-- ============================================================
-- Migration 062: Friend online presence + admin online count
-- ============================================================
-- 1. get_following_presence(): returns online status for everyone the
--    calling user follows, so the Following tab can show a "friend is
--    online" indicator.
-- 2. Hardens update_last_seen() to always update the caller's own row
--    (auth.uid()) instead of trusting the passed-in p_user_id. This
--    function is now called far more frequently (a foreground heartbeat)
--    and its output is user-facing, so a caller should not be able to
--    refresh — or spoof the "online" status of — another user's row.
-- ============================================================

-- profiles.last_seen_at was originally added in 014_notification_system.sql,
-- but has drifted out of the live schema since (likely dropped out-of-band —
-- other columns from the same migration, e.g. reminder_time/role, are still
-- present remotely). Re-add it defensively since presence now depends on it.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS last_seen_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_profiles_last_seen_at
  ON public.profiles (last_seen_at);

-- ── update_last_seen hardening ────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.update_last_seen(p_user_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.profiles
     SET last_seen_at = NOW()
   WHERE id = auth.uid();
END;
$$;

-- ── get_following_presence ─────────────────────────────────────────────────────
-- "Online" = last_seen_at within the last 2 minutes. The heartbeat in the
-- Flutter app (main.dart) calls update_last_seen every ~45s while the app is
-- in the foreground, so a 2-minute window comfortably survives a missed beat.
CREATE OR REPLACE FUNCTION public.get_following_presence()
RETURNS TABLE (
  user_id      UUID,
  is_online    BOOLEAN,
  last_seen_at TIMESTAMPTZ
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    p.id,
    (p.last_seen_at IS NOT NULL AND p.last_seen_at > now() - interval '2 minutes'),
    p.last_seen_at
  FROM public.follows f
  JOIN public.profiles p ON p.id = f.following_id
  WHERE f.follower_id = auth.uid();
$$;
