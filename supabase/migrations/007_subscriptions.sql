-- ============================================================
-- Migration 007: Subscription & Billing System
-- Run in Supabase SQL Editor after 006_shared_sets.sql
-- ============================================================

-- ─────────────────────────────────────────────
-- 1. PLAN DEFINITIONS (source of truth for limits)
-- ─────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.subscription_plans (
  id                  TEXT PRIMARY KEY,            -- 'free' | 'standard' | 'premium'
  display_name        TEXT NOT NULL,
  monthly_price_ngn   NUMERIC(10, 2) NOT NULL DEFAULT 0,
  monthly_price_usd   NUMERIC(10, 2) NOT NULL DEFAULT 0,
  yearly_price_ngn    NUMERIC(10, 2) NOT NULL DEFAULT 0,
  yearly_price_usd    NUMERIC(10, 2) NOT NULL DEFAULT 0,
  uploads_per_month   INTEGER NOT NULL,            -- -1 = unlimited (internal: 100 cap)
  max_file_size_mb    INTEGER NOT NULL,
  mcq_per_doc         INTEGER NOT NULL,
  flashcard_per_doc   INTEGER NOT NULL,
  fill_blank_per_doc  INTEGER NOT NULL,
  chat_messages_per_day INTEGER NOT NULL,          -- -1 = unlimited
  can_set_difficulty  BOOLEAN NOT NULL DEFAULT FALSE,
  can_usmle_mode      BOOLEAN NOT NULL DEFAULT FALSE,
  can_export          BOOLEAN NOT NULL DEFAULT FALSE,
  can_send_shared_sets BOOLEAN NOT NULL DEFAULT FALSE,
  streak_freezes_per_month INTEGER NOT NULL DEFAULT 0,  -- -1 = unlimited
  has_analytics       BOOLEAN NOT NULL DEFAULT FALSE,
  has_offline_mode    BOOLEAN NOT NULL DEFAULT FALSE,
  has_exam_simulation BOOLEAN NOT NULL DEFAULT FALSE,
  trial_days          INTEGER NOT NULL DEFAULT 0,
  sort_order          INTEGER NOT NULL DEFAULT 0,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Seed plan definitions
INSERT INTO public.subscription_plans VALUES
(
  'free', 'Free',
  0, 0, 0, 0,
  3, 5, 15, 10, 10, 10,
  false, false, false, false, 0,
  false, false, false, 0, 1
),
(
  'standard', 'Standard',
  3500, 6.99, 28000, 55.99,
  20, 25, 50, 40, 30, -1,
  true, false, true, true, 2,
  true, false, false, 0, 2
),
(
  'premium', 'Premium',
  6500, 14.99, 52000, 119.99,
  100, 100, 200, 150, 100, -1,
  true, true, true, true, -1,
  true, true, true, 7, 3
)
ON CONFLICT (id) DO UPDATE SET
  monthly_price_ngn   = EXCLUDED.monthly_price_ngn,
  monthly_price_usd   = EXCLUDED.monthly_price_usd,
  yearly_price_ngn    = EXCLUDED.yearly_price_ngn,
  yearly_price_usd    = EXCLUDED.yearly_price_usd,
  uploads_per_month   = EXCLUDED.uploads_per_month,
  max_file_size_mb    = EXCLUDED.max_file_size_mb,
  mcq_per_doc         = EXCLUDED.mcq_per_doc,
  flashcard_per_doc   = EXCLUDED.flashcard_per_doc,
  fill_blank_per_doc  = EXCLUDED.fill_blank_per_doc,
  chat_messages_per_day = EXCLUDED.chat_messages_per_day,
  can_set_difficulty  = EXCLUDED.can_set_difficulty,
  can_usmle_mode      = EXCLUDED.can_usmle_mode,
  can_export          = EXCLUDED.can_export,
  can_send_shared_sets = EXCLUDED.can_send_shared_sets,
  streak_freezes_per_month = EXCLUDED.streak_freezes_per_month,
  has_analytics       = EXCLUDED.has_analytics,
  has_offline_mode    = EXCLUDED.has_offline_mode,
  has_exam_simulation = EXCLUDED.has_exam_simulation,
  trial_days          = EXCLUDED.trial_days;


-- ─────────────────────────────────────────────
-- 2. BILLING FIELDS ON PROFILES
-- ─────────────────────────────────────────────
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS plan                   TEXT NOT NULL DEFAULT 'free'
    REFERENCES public.subscription_plans(id),
  ADD COLUMN IF NOT EXISTS plan_status            TEXT NOT NULL DEFAULT 'active'
    CHECK (plan_status IN ('active', 'trialing', 'past_due', 'cancelled', 'expired')),
  ADD COLUMN IF NOT EXISTS billing_currency       TEXT NOT NULL DEFAULT 'NGN'
    CHECK (billing_currency IN ('NGN', 'USD', 'GBP', 'KES', 'GHS')),
  ADD COLUMN IF NOT EXISTS country_code           TEXT NOT NULL DEFAULT 'NG',
  ADD COLUMN IF NOT EXISTS flw_customer_id        TEXT,
  ADD COLUMN IF NOT EXISTS flw_subscription_id    TEXT,
  ADD COLUMN IF NOT EXISTS flw_card_token         TEXT,          -- stored for recurring charge
  ADD COLUMN IF NOT EXISTS flw_plan_id            TEXT,          -- Flutterwave plan ID
  ADD COLUMN IF NOT EXISTS current_period_start   TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS current_period_end     TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS trial_ends_at          TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS plan_changed_at        TIMESTAMPTZ;

-- Index for subscription queries
CREATE INDEX IF NOT EXISTS idx_profiles_plan        ON public.profiles (plan);
CREATE INDEX IF NOT EXISTS idx_profiles_plan_status ON public.profiles (plan_status);
CREATE INDEX IF NOT EXISTS idx_profiles_flw_customer ON public.profiles (flw_customer_id);


-- ─────────────────────────────────────────────
-- 3. MONTHLY USAGE TRACKING (denormalized for fast quota checks)
-- ─────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.usage_tracking (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id             UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  month               DATE NOT NULL,              -- always 1st of month: DATE_TRUNC('month', NOW())
  uploads_used        INTEGER NOT NULL DEFAULT 0,
  chat_messages_used  INTEGER NOT NULL DEFAULT 0,
  updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, month)
);

CREATE INDEX IF NOT EXISTS idx_usage_user_month ON public.usage_tracking (user_id, month DESC);

-- RLS
ALTER TABLE public.usage_tracking ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can read own usage"
  ON public.usage_tracking FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Service role can manage usage"
  ON public.usage_tracking FOR ALL
  USING (true)
  WITH CHECK (true);


-- ─────────────────────────────────────────────
-- 4. BILLING EVENTS LOG (audit trail)
-- ─────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.billing_events (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  event_type      TEXT NOT NULL CHECK (event_type IN (
                    'subscription_created',
                    'subscription_renewed',
                    'subscription_cancelled',
                    'subscription_expired',
                    'payment_success',
                    'payment_failed',
                    'plan_upgraded',
                    'plan_downgraded',
                    'trial_started',
                    'trial_ended',
                    'refund_issued'
                  )),
  from_plan       TEXT,
  to_plan         TEXT,
  amount          NUMERIC(10, 2),
  currency        TEXT,
  flw_tx_ref      TEXT,                           -- Flutterwave transaction reference
  flw_tx_id       TEXT,                           -- Flutterwave transaction ID
  metadata        JSONB,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_billing_events_user    ON public.billing_events (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_billing_events_type    ON public.billing_events (event_type);
CREATE INDEX IF NOT EXISTS idx_billing_events_flw_ref ON public.billing_events (flw_tx_ref);

ALTER TABLE public.billing_events ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can read own billing events"
  ON public.billing_events FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Service role can manage billing events"
  ON public.billing_events FOR ALL
  USING (true)
  WITH CHECK (true);


-- ─────────────────────────────────────────────
-- 5. HELPER FUNCTIONS
-- ─────────────────────────────────────────────

-- Get current month's usage (upsert-safe)
CREATE OR REPLACE FUNCTION public.get_or_create_usage(p_user_id UUID)
RETURNS public.usage_tracking
LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_month DATE := DATE_TRUNC('month', NOW())::DATE;
  v_row   public.usage_tracking;
BEGIN
  INSERT INTO public.usage_tracking (user_id, month)
  VALUES (p_user_id, v_month)
  ON CONFLICT (user_id, month) DO NOTHING;

  SELECT * INTO v_row
  FROM public.usage_tracking
  WHERE user_id = p_user_id AND month = v_month;

  RETURN v_row;
END;
$$;

-- Increment upload count and return new count
CREATE OR REPLACE FUNCTION public.increment_upload_count(p_user_id UUID)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_month   DATE := DATE_TRUNC('month', NOW())::DATE;
  v_new_count INTEGER;
BEGIN
  INSERT INTO public.usage_tracking (user_id, month, uploads_used)
  VALUES (p_user_id, v_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    uploads_used = public.usage_tracking.uploads_used + 1,
    updated_at   = NOW()
  RETURNING uploads_used INTO v_new_count;

  RETURN v_new_count;
END;
$$;

-- Increment chat message count and return new count
CREATE OR REPLACE FUNCTION public.increment_chat_count(p_user_id UUID)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_month     DATE := DATE_TRUNC('month', NOW())::DATE;
  v_new_count INTEGER;
BEGIN
  INSERT INTO public.usage_tracking (user_id, month, chat_messages_used)
  VALUES (p_user_id, v_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    chat_messages_used = public.usage_tracking.chat_messages_used + 1,
    updated_at         = NOW()
  RETURNING chat_messages_used INTO v_new_count;

  RETURN v_new_count;
END;
$$;


-- ─────────────────────────────────────────────
-- 6. RLS: plans are publicly readable
-- ─────────────────────────────────────────────
ALTER TABLE public.subscription_plans ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Plans are publicly readable"
  ON public.subscription_plans FOR SELECT
  USING (true);


-- ─────────────────────────────────────────────
-- 7. Ensure existing users default to free plan
-- ─────────────────────────────────────────────
UPDATE public.profiles
SET plan = 'free', plan_status = 'active'
WHERE plan IS NULL OR plan NOT IN ('free', 'standard', 'premium');
