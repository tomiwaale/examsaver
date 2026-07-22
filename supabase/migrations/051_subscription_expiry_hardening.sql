-- ============================================================
-- Migration 051: Subscription expiry hardening
--
-- Closes the gap where a subscription could keep paid access forever if the
-- renewal/expiry webhook was never delivered (e.g. Flutterwave payment_plan not
-- configured, or a dropped charge.completed webhook).
--
--   1. billing_provider column — which channel owns the live subscription, so
--      cancel/change routes to the right provider and the app can prevent a
--      user double-subscribing on both web (Flutterwave) and Android (Play).
--   2. Backfill billing_provider for existing paid users from billing_events.
--   3. expire_lapsed_subscriptions() — downgrades paid plans whose period ended
--      (plus a 3-day grace). Google Play subscriptions are left to Play's RTDN
--      (RECOVERED / EXPIRED / REVOKED via /billing/play-webhook), which is
--      authoritative about grace period vs. account hold — so the cron only
--      finalizes Flutterwave and legacy/unknown-provider subscriptions.
--   4. Hourly pg_cron job that runs it.
--
-- The 3-day grace MUST match SUBSCRIPTION_GRACE in
-- backend/app/services/plan_enforcement.py, which applies the same cutoff at
-- read time so quota checks and the DB downgrade agree.
--
-- Requires: pg_cron (enabled by default on all Supabase projects).
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pg_cron;

-- ── 1. billing_provider column ───────────────────────────────────────────────

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS billing_provider TEXT
    CHECK (billing_provider IN ('flutterwave', 'google_play'));

CREATE INDEX IF NOT EXISTS idx_profiles_billing_provider
  ON public.profiles (billing_provider);

-- ── 2. Backfill from the most recent billing event per user ──────────────────
-- Events tagged metadata.source = 'google_play' come from Play verify / RTDN;
-- everything else is Flutterwave. Only paid users without a provider are set.

UPDATE public.profiles p
SET billing_provider = CASE
    WHEN ev.source = 'google_play' THEN 'google_play'
    ELSE 'flutterwave'
  END
FROM (
  SELECT DISTINCT ON (user_id)
    user_id,
    metadata->>'source' AS source
  FROM public.billing_events
  WHERE user_id IS NOT NULL
  ORDER BY user_id, created_at DESC
) ev
WHERE p.id = ev.user_id
  AND p.plan <> 'free'
  AND p.billing_provider IS NULL;

-- ── 3. Expiry function ───────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.expire_lapsed_subscriptions()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_count INTEGER := 0;
  r       RECORD;
BEGIN
  FOR r IN
    SELECT id, plan
    FROM public.profiles
    WHERE plan <> 'free'
      AND current_period_end IS NOT NULL
      AND current_period_end < (now() - INTERVAL '3 days')
      -- Leave Google Play subs to Play's RTDN; only finalize Flutterwave /
      -- legacy rows whose provider we can't attribute to Play.
      AND (billing_provider IS NULL OR billing_provider = 'flutterwave')
  LOOP
    UPDATE public.profiles
    SET plan            = 'free',
        plan_status     = 'expired',
        plan_changed_at = now()
    WHERE id = r.id;

    INSERT INTO public.billing_events (user_id, event_type, from_plan, to_plan, metadata)
    VALUES (
      r.id,
      'subscription_expired',
      r.plan,
      'free',
      jsonb_build_object('source', 'expiry_cron')
    );

    v_count := v_count + 1;
  END LOOP;

  RETURN v_count;
END;
$$;

-- ── 4. Hourly cron (runs at :07 every hour) ──────────────────────────────────

SELECT cron.unschedule('expire-lapsed-subscriptions')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'expire-lapsed-subscriptions'
);

SELECT cron.schedule(
  'expire-lapsed-subscriptions',
  '7 * * * *',
  $$ SELECT public.expire_lapsed_subscriptions(); $$
);
