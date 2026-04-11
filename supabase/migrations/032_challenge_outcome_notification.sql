-- ============================================================
-- Migration 032: Notify challenger when a challenge expires or is declined
--
-- When a challenge_session transitions from 'pending' to 'expired'
-- or 'declined', a Postgres trigger fires and calls the
-- notify-challenge-outcome edge function via pg_net so the
-- challenger gets a push notification even if their app is closed.
--
-- Requires: pg_net (enabled in migration 031).
-- ============================================================

-- ── Trigger function ─────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION notify_challenge_outcome()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  -- Only fire when a pending session becomes expired or declined
  IF OLD.status = 'pending' AND NEW.status IN ('expired', 'declined') THEN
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

-- ── Attach trigger ────────────────────────────────────────────────────────────

DROP TRIGGER IF EXISTS on_challenge_outcome ON challenge_sessions;

CREATE TRIGGER on_challenge_outcome
  AFTER UPDATE OF status ON challenge_sessions
  FOR EACH ROW
  EXECUTE FUNCTION notify_challenge_outcome();
