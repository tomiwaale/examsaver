-- ============================================================
-- Migration 034: Notify challenger when opponent accepts (pending → active)
--
-- Extends the existing notify_challenge_outcome trigger to also
-- fire when a challenge session transitions from 'pending' to
-- 'active', so the challenger gets a push notification with a
-- deep link to the live match even if their app is in the background.
-- ============================================================

CREATE OR REPLACE FUNCTION notify_challenge_outcome()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  -- Fire for pending → active, pending → expired, pending → declined
  IF OLD.status = 'pending' AND NEW.status IN ('active', 'expired', 'declined') THEN
    PERFORM net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url')
                   || '/functions/v1/notify-challenge-outcome',
      headers => jsonb_build_object(
        'Content-Type',  'application/json',
        'x-cron-secret', (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => jsonb_build_object('session_id', NEW.id)
    );
  END IF;
  RETURN NEW;
END;
$$;
