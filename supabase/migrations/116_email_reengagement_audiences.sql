-- ============================================================
-- Migration 116: Email re-engagement audiences
--
-- Keeps the definition of a dormant / never-engaged app user in the database
-- so the dashboard preview and the actual Edge Function send resolve exactly
-- the same recipients.
-- ============================================================

-- A user is "engaged" once they have either recorded an app session or
-- visited a tracked feature. An account may have a last_seen_at value without
-- either (for example, it opened and closed before visiting a feature), which
-- is why this is intentionally not derived from last_seen_at alone.
CREATE OR REPLACE FUNCTION public.admin_user_engagement_statuses()
RETURNS TABLE (
  user_id UUID,
  has_engaged BOOLEAN
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    p.id AS user_id,
    (
      EXISTS (SELECT 1 FROM public.app_sessions s WHERE s.user_id = p.id)
      OR EXISTS (SELECT 1 FROM public.feature_events f WHERE f.user_id = p.id)
    ) AS has_engaged
  FROM public.profiles p;
$$;

-- Returns a bounded app-user audience for email campaigns. p_inactive_before
-- is deliberately a timestamp calculated by the trusted Edge Function, not a
-- date supplied directly to SQL by the browser.
CREATE OR REPLACE FUNCTION public.email_campaign_target_user_ids(
  p_plan_status TEXT[] DEFAULT NULL,
  p_country_code TEXT[] DEFAULT NULL,
  p_min_last_seen_at TIMESTAMPTZ DEFAULT NULL,
  p_engagement_state TEXT DEFAULT 'all',
  p_inactive_before TIMESTAMPTZ DEFAULT NULL,
  p_limit INTEGER DEFAULT 1000
)
RETURNS TABLE (user_id UUID)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.id AS user_id
  FROM public.profiles p
  WHERE NOT p.is_banned
    AND (p_plan_status IS NULL OR p.plan_status = ANY(p_plan_status))
    AND (p_country_code IS NULL OR p.country_code = ANY(p_country_code))
    AND (p_min_last_seen_at IS NULL OR p.last_seen_at >= p_min_last_seen_at)
    AND (
      p_engagement_state = 'all'
      OR (
        p_inactive_before IS NOT NULL
        AND p_engagement_state = 'inactive'
        -- Someone who has never opened the app becomes inactive only after
        -- they have had the same grace period since registration.
        AND COALESCE(p.last_seen_at, p.created_at) < p_inactive_before
      )
      OR (
        p_inactive_before IS NOT NULL
        AND p_engagement_state = 'never_engaged'
        AND p.created_at < p_inactive_before
        AND NOT EXISTS (SELECT 1 FROM public.app_sessions s WHERE s.user_id = p.id)
        AND NOT EXISTS (SELECT 1 FROM public.feature_events f WHERE f.user_id = p.id)
      )
      OR (
        p_inactive_before IS NOT NULL
        AND p_engagement_state = 'reengagement'
        AND (
          COALESCE(p.last_seen_at, p.created_at) < p_inactive_before
          OR (
            p.created_at < p_inactive_before
            AND NOT EXISTS (SELECT 1 FROM public.app_sessions s WHERE s.user_id = p.id)
            AND NOT EXISTS (SELECT 1 FROM public.feature_events f WHERE f.user_id = p.id)
          )
        )
      )
    )
  ORDER BY COALESCE(p.last_seen_at, p.created_at) ASC, p.id ASC
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 1000), 1), 5000);
$$;

REVOKE ALL ON FUNCTION public.admin_user_engagement_statuses() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_user_engagement_statuses() TO service_role;

REVOKE ALL ON FUNCTION public.email_campaign_target_user_ids(TEXT[], TEXT[], TIMESTAMPTZ, TEXT, TIMESTAMPTZ, INTEGER)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.email_campaign_target_user_ids(TEXT[], TEXT[], TIMESTAMPTZ, TEXT, TIMESTAMPTZ, INTEGER)
  TO service_role;
