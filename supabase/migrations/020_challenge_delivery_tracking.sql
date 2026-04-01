-- ============================================================
-- Migration 020: Challenge Delivery Tracking
-- ============================================================
-- 1. Track when an invite is first seen by the recipient.
-- 2. Delay the accept expiry window until the invite is opened.
-- 3. Track notification retry attempts for backend reminder jobs.

ALTER TABLE public.challenge_sessions
  ADD COLUMN IF NOT EXISTS seen_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS notification_attempts INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_notification_attempt_at TIMESTAMPTZ;

ALTER TABLE public.challenge_sessions
  ALTER COLUMN expires_at DROP NOT NULL,
  ALTER COLUMN expires_at DROP DEFAULT;

-- Preserve current behavior for any already-live pending invites that were
-- created before this migration existed.
UPDATE public.challenge_sessions
SET seen_at = COALESCE(seen_at, created_at)
WHERE status = 'pending'
  AND seen_at IS NULL
  AND expires_at IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_challenge_sessions_delivery
  ON public.challenge_sessions(status, seen_at, last_notification_attempt_at);

CREATE OR REPLACE FUNCTION public.expire_challenge_sessions()
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE public.challenge_sessions
  SET status = 'expired'
  WHERE status = 'pending'
    AND expires_at IS NOT NULL
    AND expires_at < NOW();
$$;

CREATE OR REPLACE FUNCTION public.mark_challenge_invite_seen(p_session_id UUID)
RETURNS void
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  UPDATE public.challenge_sessions
  SET seen_at = COALESCE(seen_at, NOW()),
      expires_at = COALESCE(expires_at, NOW() + INTERVAL '4 minutes')
  WHERE id = p_session_id
    AND opponent_id = auth.uid()
    AND status = 'pending';
END;
$$;

CREATE OR REPLACE FUNCTION public.record_challenge_notification_attempt(
  p_session_id UUID
)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE public.challenge_sessions
  SET notification_attempts = COALESCE(notification_attempts, 0) + 1,
      last_notification_attempt_at = NOW()
  WHERE id = p_session_id
    AND status = 'pending'
    AND seen_at IS NULL;
$$;
