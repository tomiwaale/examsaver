-- ============================================================
-- Migration 061: Schedule the two notification cron jobs that
-- were implemented but never wired up.
--
-- 1. retry-challenge-notifications — every 5 minutes.
--    Re-sends the push for a pending 1v1 challenge invite that
--    hasn't been seen yet (e.g. the opponent's device was
--    offline for the first attempt). The function itself only
--    acts on sessions whose last_notification_attempt_at is
--    older than retry_interval_seconds (default 60s), so a
--    tight cadence just means it notices due retries promptly —
--    it's a no-op for everything else.
--
-- 2. send-reengagement-notifications — 16:00 UTC (17:00 WAT)
--    daily. Pings users who've been inactive for 2+ days
--    (min_days_away default). Scheduled off-peak relative to
--    the existing daily jobs (08:00 morning greeting, 13:00
--    due-review, 18:00 streak reminder).
--
-- Requires: pg_cron and pg_net extensions (already enabled by
-- migration 031).
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- ── 1. Challenge invite retry sweep — every 5 minutes ────────────────────────
SELECT cron.unschedule('retry-challenge-notifications')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'retry-challenge-notifications'
);

SELECT cron.schedule(
  'retry-challenge-notifications',
  '*/5 * * * *',
  $$
    SELECT net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url') || '/functions/v1/retry-challenge-notifications',
      headers => jsonb_build_object(
        'Content-Type',  'application/json',
        'Authorization', 'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
        'x-cron-secret', (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => '{}'::jsonb
    );
  $$
);

-- ── 2. Re-engagement ("we miss you") — 16:00 UTC daily ───────────────────────
SELECT cron.unschedule('send-reengagement-notifications')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'send-reengagement-notifications'
);

SELECT cron.schedule(
  'send-reengagement-notifications',
  '0 16 * * *',
  $$
    SELECT net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url') || '/functions/v1/send-reengagement-notifications',
      headers => jsonb_build_object(
        'Content-Type',  'application/json',
        'Authorization', 'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
        'x-cron-secret', (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => '{}'::jsonb
    );
  $$
);
