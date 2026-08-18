-- ============================================================
-- Migration 064: Repair migration 020 (challenge delivery tracking)
--
-- Migration 020 is recorded in the remote migration history but its
-- DDL never actually ran: challenge_sessions was missing seen_at,
-- notification_attempts and last_notification_attempt_at, and both
-- mark_challenge_invite_seen() and
-- record_challenge_notification_attempt() did not exist.
--
-- Because those columns were missing, every challenge-invite push
-- failed: the shared loader in functions/_shared/challenge-invite.ts
-- selects seen_at, so send-challenge-notification and
-- retry-challenge-notifications both 500'd with
-- "column challenge_sessions.seen_at does not exist". The Flutter
-- caller swallows that failure (best-effort try/catch), so invites
-- were created silently with no notification ever delivered.
--
-- 020 cannot be re-run via db push once it is marked applied, so its
-- body is re-applied here. Everything below is idempotent.
-- ============================================================

ALTER TABLE public.challenge_sessions
  ADD COLUMN IF NOT EXISTS seen_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS notification_attempts INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_notification_attempt_at TIMESTAMPTZ;

-- The accept window must not start counting down until the recipient
-- actually opens the invite, so expires_at is set by
-- mark_challenge_invite_seen() rather than at insert time. The Flutter
-- model already treats it as nullable (`acceptWindowStarted =>
-- expiresAt != null`).
ALTER TABLE public.challenge_sessions
  ALTER COLUMN expires_at DROP NOT NULL,
  ALTER COLUMN expires_at DROP DEFAULT;

-- Pending invites created while the old insert-time default was live
-- already have a running clock; treat them as seen so the retry sweep
-- does not now re-notify people about stale invites.
UPDATE public.challenge_sessions
SET seen_at = COALESCE(seen_at, created_at)
WHERE status = 'pending'
  AND seen_at IS NULL
  AND expires_at IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_challenge_sessions_delivery
  ON public.challenge_sessions(status, seen_at, last_notification_attempt_at);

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
