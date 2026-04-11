-- ============================================================
-- Migration 031: Schedule daily push notification cron jobs
--
-- 1. send-morning-greeting  — 08:00 UTC (09:00 WAT)
--    Motivational greeting sent to all users every morning.
--
-- 2. send-streak-reminders  — 18:00 UTC (19:00 WAT)
--    Sent only to users with an active streak who haven't
--    studied today. Tells them to do a quick MCQ / flashcard
--    / fill-in-blank to keep their streak alive.
--
-- Requires: pg_cron and pg_net extensions (enabled by default
-- on all Supabase projects).
-- ============================================================

-- Enable extensions if not already on
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- Remove any existing schedule with the same name so this migration
-- is safe to re-run.
SELECT cron.unschedule('send-morning-greeting')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'send-morning-greeting'
);

-- ── 1. Morning greeting — 08:00 UTC (09:00 WAT) ──────────────────────────────
SELECT cron.schedule(
  'send-morning-greeting',
  '0 8 * * *',
  $$
    SELECT net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url') || '/functions/v1/send-morning-greeting',
      headers => jsonb_build_object(
        'Content-Type',    'application/json',
        'Authorization',   'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
        'x-cron-secret',   (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => '{}'::jsonb
    );
  $$
);

-- ── 2. Streak reminder — 18:00 UTC (19:00 WAT) ───────────────────────────────
SELECT cron.unschedule('send-streak-reminders')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'send-streak-reminders'
);

SELECT cron.schedule(
  'send-streak-reminders',
  '0 18 * * *',
  $$
    SELECT net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url') || '/functions/v1/send-streak-reminders',
      headers => jsonb_build_object(
        'Content-Type',    'application/json',
        'Authorization',   'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
        'x-cron-secret',   (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => '{}'::jsonb
    );
  $$
);
