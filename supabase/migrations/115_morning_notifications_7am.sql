-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 115: Morning notifications at 07:00, not 09:00
-- ─────────────────────────────────────────────────────────────────────────────
--
-- Two notifications land at 9am, both gated on the same daily_reminder pref:
--
--   1. send-morning-greeting — server push on pg_cron, 08:00 UTC (09:00 WAT).
--      Moves to 06:00 UTC = 07:00 WAT. Nigeria keeps no daylight saving, so
--      the offset never drifts.
--
--   2. The on-device daily reminder — scheduled by the app on every home load
--      at profiles.reminder_time, in the phone's own timezone. Nothing in the
--      app lets a user change reminder_time, so every '09:00' in the table is
--      the default rather than a choice, and moving them all is safe. Installed
--      apps pick the new time up on their next home load; no release needed.
--
-- The only UPDATE triggers on profiles are `UPDATE OF email`, so the bulk
-- update below fires none of them.
--
-- Depends on: 014 (reminder_time), 068 (call_edge_function cron pattern).
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. Server morning greeting: 06:00 UTC = 07:00 WAT
-- ═══════════════════════════════════════════════════════════════════════════

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'send-morning-greeting') THEN
    PERFORM cron.unschedule('send-morning-greeting');
  END IF;
  PERFORM cron.schedule(
    'send-morning-greeting',
    '0 6 * * *',
    format(
      'SELECT public.call_edge_function(%L, %L::jsonb);',
      'send-morning-greeting',
      '{}'
    )
  );
END $$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. On-device daily reminder: 07:00 local
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.profiles
  ALTER COLUMN reminder_time SET DEFAULT '07:00';

UPDATE public.profiles
   SET reminder_time = '07:00'
 WHERE reminder_time = '09:00';
