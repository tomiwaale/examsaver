-- ============================================================
-- Migration 048: Due-review push reminders
--
-- 1. get_due_review_counts() — for each user, counts flashcards
--    that are due for spaced-repetition re-review right now.
--    card_reviews holds exactly one current-state row per card
--    (unique on user_id, study_set_id, card_id — see migration
--    009, which also added card_reviews_user_due_idx for this
--    exact access pattern), so this is a plain indexed filter —
--    the append-only review history lives separately in
--    card_review_events and isn't needed here.
--
-- 2. send-due-review-reminders cron — 13:00 UTC (14:00 WAT) daily.
--    Only reaches users who currently have >=1 due card, so it's
--    self-limiting: once someone clears their queue for the day
--    (or never had one), they simply don't appear in the result
--    and get no notification.
--
-- Requires: pg_cron and pg_net extensions (enabled by default
-- on all Supabase projects).
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- ── Due counts per user ───────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION get_due_review_counts()
RETURNS TABLE(user_id UUID, due_count BIGINT)
LANGUAGE sql
SECURITY DEFINER
STABLE
AS $$
  SELECT cr.user_id, COUNT(*) AS due_count
  FROM public.card_reviews cr
  WHERE cr.next_review_at <= now()
  GROUP BY cr.user_id;
$$;

-- ── Cron: every day 13:00 UTC (14:00 WAT) ────────────────────────────────────

SELECT cron.unschedule('send-due-review-reminders')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'send-due-review-reminders'
);

SELECT cron.schedule(
  'send-due-review-reminders',
  '0 13 * * *',
  $$
    SELECT net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url') || '/functions/v1/send-due-review-reminders',
      headers => jsonb_build_object(
        'Content-Type',  'application/json',
        'Authorization', 'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
        'x-cron-secret', (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => '{}'::jsonb
    );
  $$
);
