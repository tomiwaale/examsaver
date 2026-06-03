-- ============================================================
-- Migration 047: Weekly progress digest
--
-- 1. get_weekly_stats(week_start) — aggregates card reviews and
--    challenge wins per user for the given ISO week.
--
-- 2. send-weekly-digest cron — 10:00 UTC (11:00 WAT) every Sunday.
--    Calls the edge function which sends each user a personalised
--    recap: cards reviewed, streak, and challenges won.
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- ── Helper: weekly stats per user ────────────────────────────────────────────
-- Returns one row per user who has any activity (cards or challenges) since
-- week_start. Users not in the result have 0 for both counts.

CREATE OR REPLACE FUNCTION get_weekly_stats(week_start TIMESTAMPTZ)
RETURNS TABLE(
  user_id     UUID,
  cards_reviewed BIGINT,
  challenges_won BIGINT
)
LANGUAGE sql
SECURITY DEFINER
STABLE
AS $$
  WITH card_counts AS (
    SELECT cr.user_id, COUNT(*) AS cards_reviewed
    FROM   card_reviews cr
    WHERE  cr.reviewed_at >= week_start
    GROUP  BY cr.user_id
  ),
  -- Score each completed session for both players
  session_scores AS (
    SELECT
      s.id                                                            AS session_id,
      s.challenger_id,
      s.opponent_id,
      COALESCE(SUM(CASE WHEN a.user_id = s.challenger_id THEN a.points ELSE 0 END), 0) AS challenger_score,
      COALESCE(SUM(CASE WHEN a.user_id = s.opponent_id   THEN a.points ELSE 0 END), 0) AS opponent_score
    FROM   challenge_sessions s
    LEFT JOIN challenge_answers a ON a.session_id = s.id
    WHERE  s.status       = 'completed'
      AND  s.completed_at >= week_start
    GROUP  BY s.id, s.challenger_id, s.opponent_id
  ),
  -- Flatten to one win row per winning user
  win_rows AS (
    SELECT challenger_id AS user_id
    FROM   session_scores
    WHERE  challenger_score > opponent_score
    UNION ALL
    SELECT opponent_id AS user_id
    FROM   session_scores
    WHERE  opponent_score > challenger_score
  ),
  win_counts AS (
    SELECT user_id, COUNT(*) AS challenges_won
    FROM   win_rows
    GROUP  BY user_id
  ),
  active_users AS (
    SELECT user_id FROM card_counts
    UNION
    SELECT user_id FROM win_counts
  )
  SELECT
    u.user_id,
    COALESCE(c.cards_reviewed,  0) AS cards_reviewed,
    COALESCE(w.challenges_won,  0) AS challenges_won
  FROM   active_users u
  LEFT JOIN card_counts c USING (user_id)
  LEFT JOIN win_counts  w USING (user_id);
$$;

-- ── Cron: every Sunday 10:00 UTC (11:00 WAT) ─────────────────────────────────

SELECT cron.unschedule('send-weekly-digest')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'send-weekly-digest'
);

SELECT cron.schedule(
  'send-weekly-digest',
  '0 10 * * 0',
  $$
    SELECT net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url') || '/functions/v1/send-weekly-digest',
      headers => jsonb_build_object(
        'Content-Type',  'application/json',
        'Authorization', 'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
        'x-cron-secret', (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => '{}'::jsonb
    );
  $$
);
