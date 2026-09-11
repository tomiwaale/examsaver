-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 095 — Weekly billing
--
-- Adds a weekly billing cycle alongside monthly and yearly, and repairs the two
-- places that silently assumed a month.
--
-- DEPLOY ORDER: apply this migration BEFORE deploying the backend that reads
-- profiles.billing_cycle. fetch_profile() in plan_enforcement.py degrades to
-- the monthly window if the column is missing, so the wrong order is survivable
-- rather than an outage — but it does mean weekly subscribers get a 3-day grace
-- until this lands.
--
-- Four decisions worth recording:
--
--   1. The cycle is stored on profiles, not inferred. It was previously only in
--      billing_events.metadata -> 'billing_cycle', which is the wrong shape for
--      a read-time check: every quota call would have to join the event log to
--      learn how long the current period is. current_period_end - start would
--      also work arithmetically, but a renewal rewrites both and a mid-period
--      plan change rewrites neither consistently, so the derived answer drifts.
--      One column, written by the same webhook handlers that write the period.
--
--   2. Grace scales with the cycle, and that is the whole point of this
--      migration. The 3-day window in 051 and in campaign_plan_source() (092)
--      covers webhook lag and card retries — on a 31-day period it is 10%, on a
--      7-day period it is 43%. Left alone, a weekly subscriber who lapses keeps
--      paid access for 10 days, and — because the campaign reads paid status
--      through that same window — stays eligible for the FOLLOWING week's draw
--      on a single charge. With real money on the draw that is not a rounding
--      error, it is a free second entry.
--
--      campaign_grace_days() is the one definition; it MUST stay equal to
--      CYCLE_GRACE_DAYS in backend/app/services/plan_enforcement.py.
--
--   3. The backfill reads period length, not billing_events. Every row that
--      exists today was bought monthly or yearly, and a period longer than 300
--      days can only be a yearly one. Rows with no period at all (free users,
--      and comped rows that never had one) take the 'monthly' default, which is
--      what the code assumed for them yesterday.
--
--   4. Weekly prices are seeded, not left at 0. resolve_plan_amount() treats 0
--      as "not configured" and falls back to the hardcoded PLAN_PRICES_WEEKLY,
--      so an unseeded column would work but would take pricing out of the
--      admin's hands — the opposite of what subscription_plans is for.
--
-- Depends on: 007 (profiles billing columns, subscription_plans), 051
--             (expire_lapsed_subscriptions), 092 (campaign eligibility).
-- ─────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. profiles.billing_cycle — how long the current paid period runs
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS billing_cycle TEXT NOT NULL DEFAULT 'monthly';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'profiles_billing_cycle_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_billing_cycle_check
      CHECK (billing_cycle IN ('weekly', 'monthly', 'yearly'));
  END IF;
END $$;

-- Backfill: only a yearly purchase can produce a period over 300 days.
UPDATE public.profiles
   SET billing_cycle = 'yearly'
 WHERE current_period_start IS NOT NULL
   AND current_period_end   IS NOT NULL
   AND current_period_end - current_period_start > INTERVAL '300 days'
   AND billing_cycle <> 'yearly';


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. Weekly prices on subscription_plans
-- ═══════════════════════════════════════════════════════════════════════════
--
-- resolve_plan_amount() (backend/app/api/routes/billing.py) builds the column
-- name as '<cycle>_price_<currency>', so these two columns are the entire
-- server-side change needed to price the weekly plan, and /dashboard/pricing
-- can edit them like any other price.
--
-- Weekly is priced ABOVE a quarter of the monthly price on purpose: it buys a
-- lower barrier to the first charge, not a cheaper year. Standard is ₦3,500/mo
-- against ₦1,200/wk; Premium ₦6,500/mo against ₦2,200/wk.

ALTER TABLE public.subscription_plans
  ADD COLUMN IF NOT EXISTS weekly_price_ngn NUMERIC(10, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS weekly_price_usd NUMERIC(10, 2) NOT NULL DEFAULT 0;

UPDATE public.subscription_plans SET weekly_price_ngn = 0,    weekly_price_usd = 0    WHERE id = 'free';
UPDATE public.subscription_plans SET weekly_price_ngn = 1200, weekly_price_usd = 2.49 WHERE id = 'standard';
UPDATE public.subscription_plans SET weekly_price_ngn = 2200, weekly_price_usd = 4.99 WHERE id = 'premium';


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. campaign_grace_days — the single definition of the grace window
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.campaign_grace_days(p_billing_cycle TEXT)
RETURNS INT
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE WHEN p_billing_cycle = 'weekly' THEN 1 ELSE 3 END;
$$;

COMMENT ON FUNCTION public.campaign_grace_days(TEXT) IS
  'Post-expiry grace in days, by billing cycle. Must equal CYCLE_GRACE_DAYS in '
  'backend/app/services/plan_enforcement.py and the window in '
  'expire_lapsed_subscriptions() (051).';


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. expire_lapsed_subscriptions — downgrade weekly plans on the same schedule
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Re-stated from 051 with the fixed INTERVAL '3 days' replaced by the
-- per-cycle window. Everything else about the function is unchanged; see 051
-- for why it exists and why it only finalises Flutterwave/legacy rows.

CREATE OR REPLACE FUNCTION public.expire_lapsed_subscriptions()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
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
      AND current_period_end
            < now() - (public.campaign_grace_days(billing_cycle) || ' days')::INTERVAL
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


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. campaign_plan_source — read paid status through the right window
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Signature gains p_billing_cycle, so the 5-argument version from 092 is
-- dropped rather than left behind as an overload that would silently keep the
-- 3-day window alive for any caller that missed the update.

DROP FUNCTION IF EXISTS public.campaign_plan_source(TEXT, TEXT, TIMESTAMPTZ, BOOLEAN, TIMESTAMPTZ);

CREATE OR REPLACE FUNCTION public.campaign_plan_source(
  p_plan          TEXT,
  p_plan_status   TEXT,
  p_period_end    TIMESTAMPTZ,
  p_has_payment   BOOLEAN,
  p_bonus_until   TIMESTAMPTZ,
  p_billing_cycle TEXT DEFAULT 'monthly'
)
RETURNS TEXT
LANGUAGE sql
STABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_plan IS DISTINCT FROM 'free'
     AND (p_period_end IS NULL
          OR p_period_end >= NOW()
             - (public.campaign_grace_days(p_billing_cycle) || ' days')::INTERVAL)
    THEN CASE
           WHEN p_plan_status = 'trialing'      THEN 'trial'
           WHEN COALESCE(p_has_payment, FALSE)  THEN 'paid'
           ELSE 'comped'
         END
    WHEN p_bonus_until IS NOT NULL AND p_bonus_until > NOW() THEN 'bonus'
    ELSE 'none'
  END;
$$;

REVOKE ALL ON FUNCTION public.campaign_plan_source(TEXT, TEXT, TIMESTAMPTZ, BOOLEAN, TIMESTAMPTZ, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.campaign_plan_source(TEXT, TEXT, TIMESTAMPTZ, BOOLEAN, TIMESTAMPTZ, TEXT) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 6. The three 092 readers, re-stated to pass the cycle through
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Bodies are unchanged from 092 apart from carrying billing_cycle into
-- campaign_plan_source(). See 092 for the reasoning behind each one.
--
-- All three are DROPped first: each gains a column in its RETURNS TABLE, and
-- CREATE OR REPLACE cannot change the return type of an existing function.

DROP FUNCTION IF EXISTS public.campaign_eligible_users(INT, TEXT[]);
DROP FUNCTION IF EXISTS public.campaign_eligibility_stats(INT);
DROP FUNCTION IF EXISTS public.campaign_conversion_targets(INT, TEXT, INT);

CREATE OR REPLACE FUNCTION public.campaign_eligible_users(
  p_min_streak INT     DEFAULT 7,
  p_sources    TEXT[]  DEFAULT ARRAY['paid']
)
RETURNS TABLE (
  user_id            UUID,
  display_name       TEXT,
  username           TEXT,
  email              TEXT,
  phone              TEXT,
  avatar_url         TEXT,
  plan               TEXT,
  plan_status        TEXT,
  plan_source        TEXT,
  billing_cycle      TEXT,
  current_period_end TIMESTAMPTZ,
  streak             INT,
  streak_last_date   DATE,
  studied_today      BOOLEAN,
  freeze_active      BOOLEAN,
  active_days_7d     INT,
  quizzes_7d         INT,
  xp                 INT,
  joined_at          TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  IF p_min_streak IS NULL OR p_min_streak < 1 THEN
    RAISE EXCEPTION 'p_min_streak must be at least 1.' USING ERRCODE = 'X0002';
  END IF;

  IF p_sources IS NULL OR cardinality(p_sources) = 0 THEN
    RAISE EXCEPTION 'p_sources must name at least one plan source.' USING ERRCODE = 'X0002';
  END IF;

  IF EXISTS (
    SELECT 1 FROM unnest(p_sources) s
    WHERE s NOT IN ('paid', 'trial', 'comped', 'bonus', 'none')
  ) THEN
    RAISE EXCEPTION 'p_sources may only contain paid, trial, comped, bonus or none.'
      USING ERRCODE = 'X0002';
  END IF;

  RETURN QUERY
  WITH live AS (
    SELECT p.*
    FROM public.profiles p
    WHERE p.is_banned IS NOT TRUE
      AND p.streak >= p_min_streak
      AND p.streak_last_date >= CURRENT_DATE - 1
  ),
  activity AS (
    SELECT fe.user_id,
           COUNT(DISTINCT (fe.visited_at AT TIME ZONE 'UTC')::DATE)::INT AS days
    FROM public.feature_events fe
    WHERE fe.visited_at >= NOW() - INTERVAL '7 days'
      AND fe.feature = ANY (public.campaign_study_features())
      AND fe.user_id IN (SELECT l.id FROM live l)
    GROUP BY fe.user_id
  ),
  quizzes AS (
    SELECT qa.user_id, COUNT(*)::INT AS n
    FROM public.quiz_attempts qa
    WHERE qa.completed_at >= NOW() - INTERVAL '7 days'
      AND qa.user_id IN (SELECT l.id FROM live l)
    GROUP BY qa.user_id
  )
  SELECT
    l.id,
    l.display_name,
    l.username,
    l.email,
    l.phone,
    l.avatar_url,
    l.plan,
    l.plan_status,
    src.source,
    l.billing_cycle,
    l.current_period_end,
    l.streak,
    l.streak_last_date,
    (l.streak_last_date = CURRENT_DATE)                                    AS studied_today,
    (l.streak_frozen_until IS NOT NULL
       AND l.streak_frozen_until >= CURRENT_DATE)                          AS freeze_active,
    COALESCE(a.days, 0),
    COALESCE(q.n, 0),
    l.xp,
    l.created_at
  FROM live l
  LEFT JOIN public.referral_accounts ra ON ra.user_id = l.id
  LEFT JOIN activity a  ON a.user_id = l.id
  LEFT JOIN quizzes  q  ON q.user_id = l.id
  CROSS JOIN LATERAL (
    SELECT public.campaign_plan_source(
             l.plan,
             l.plan_status,
             l.current_period_end,
             public.campaign_has_paid(l.id),
             ra.bonus_pro_until,
             l.billing_cycle
           ) AS source
  ) src
  WHERE src.source = ANY (p_sources)
  ORDER BY l.streak DESC, l.xp DESC, l.created_at ASC;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_eligible_users(INT, TEXT[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.campaign_eligible_users(INT, TEXT[]) TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.campaign_eligibility_stats(
  p_min_streak INT DEFAULT 7
)
RETURNS TABLE (
  eligible           BIGINT,
  eligible_at_risk   BIGINT,
  paying_subscribers BIGINT,
  weekly_subscribers BIGINT,
  upgrade_pool       BIGINT,
  almost_pool        BIGINT,
  reengage_pool      BIGINT,
  trial_pool         BIGINT,
  comped_pool        BIGINT,
  bonus_pool         BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  IF p_min_streak IS NULL OR p_min_streak < 1 THEN
    RAISE EXCEPTION 'p_min_streak must be at least 1.' USING ERRCODE = 'X0002';
  END IF;

  RETURN QUERY
  WITH base AS (
    SELECT p.id, p.plan, p.plan_status, p.current_period_end, p.billing_cycle,
           p.streak, p.streak_last_date, ra.bonus_pro_until
    FROM public.profiles p
    LEFT JOIN public.referral_accounts ra ON ra.user_id = p.id
    WHERE p.is_banned IS NOT TRUE
      AND (p.plan IS DISTINCT FROM 'free' OR p.streak > 0)
  ),
  scored AS (
    SELECT
      b.*,
      public.campaign_plan_source(
        b.plan, b.plan_status, b.current_period_end,
        public.campaign_has_paid(b.id), b.bonus_pro_until, b.billing_cycle
      ) AS source,
      (b.streak_last_date >= CURRENT_DATE - 1)                      AS streak_alive,
      (b.streak >= p_min_streak
         AND b.streak_last_date >= CURRENT_DATE - 1)                AS live_streak
    FROM base b
  )
  SELECT
    COUNT(*) FILTER (WHERE s.live_streak AND s.source = 'paid'),
    COUNT(*) FILTER (WHERE s.live_streak AND s.source = 'paid'
                       AND s.streak_last_date < CURRENT_DATE),
    COUNT(*) FILTER (WHERE s.source = 'paid'),
    COUNT(*) FILTER (WHERE s.source = 'paid' AND s.billing_cycle = 'weekly'),
    COUNT(*) FILTER (WHERE s.live_streak AND s.source = 'none'),
    COUNT(*) FILTER (WHERE s.source = 'paid' AND NOT s.live_streak
                       AND s.streak_alive
                       AND s.streak >= GREATEST(1, p_min_streak - 3)),
    COUNT(*) FILTER (WHERE s.source = 'paid' AND NOT s.live_streak
                       AND NOT (s.streak_alive
                                  AND s.streak >= GREATEST(1, p_min_streak - 3))),
    COUNT(*) FILTER (WHERE s.live_streak AND s.source = 'trial'),
    COUNT(*) FILTER (WHERE s.live_streak AND s.source = 'comped'),
    COUNT(*) FILTER (WHERE s.live_streak AND s.source = 'bonus')
  FROM scored s;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_eligibility_stats(INT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.campaign_eligibility_stats(INT) TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.campaign_conversion_targets(
  p_min_streak INT  DEFAULT 7,
  p_bucket     TEXT DEFAULT 'upgrade',
  p_limit      INT  DEFAULT 200
)
RETURNS TABLE (
  user_id          UUID,
  display_name     TEXT,
  username         TEXT,
  email            TEXT,
  phone            TEXT,
  avatar_url       TEXT,
  plan             TEXT,
  plan_source      TEXT,
  billing_cycle    TEXT,
  streak           INT,
  streak_last_date DATE,
  days_to_qualify  INT,
  xp               INT,
  joined_at        TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  IF p_min_streak IS NULL OR p_min_streak < 1 THEN
    RAISE EXCEPTION 'p_min_streak must be at least 1.' USING ERRCODE = 'X0002';
  END IF;

  IF p_bucket NOT IN ('upgrade', 'almost', 'reengage') THEN
    RAISE EXCEPTION 'p_bucket must be upgrade, almost or reengage.'
      USING ERRCODE = 'X0002';
  END IF;

  RETURN QUERY
  WITH base AS (
    SELECT p.id, p.display_name, p.username, p.email, p.phone, p.avatar_url,
           p.plan, p.plan_status, p.current_period_end, p.billing_cycle, p.streak,
           p.streak_last_date, p.xp, p.created_at, ra.bonus_pro_until
    FROM public.profiles p
    LEFT JOIN public.referral_accounts ra ON ra.user_id = p.id
    WHERE p.is_banned IS NOT TRUE
      AND (p.plan IS DISTINCT FROM 'free' OR p.streak > 0)
  ),
  scored AS (
    SELECT
      b.*,
      public.campaign_plan_source(
        b.plan, b.plan_status, b.current_period_end,
        public.campaign_has_paid(b.id), b.bonus_pro_until, b.billing_cycle
      ) AS source,
      (b.streak_last_date >= CURRENT_DATE - 1)     AS streak_alive,
      (b.streak >= p_min_streak
         AND b.streak_last_date >= CURRENT_DATE - 1) AS live_streak
    FROM base b
  )
  SELECT
    s.id, s.display_name, s.username, s.email, s.phone, s.avatar_url,
    s.plan, s.source, s.billing_cycle, s.streak, s.streak_last_date,
    CASE WHEN p_bucket = 'reengage' THEN NULL
         ELSE GREATEST(0, p_min_streak - s.streak) END,
    s.xp, s.created_at
  FROM scored s
  WHERE CASE p_bucket
          WHEN 'upgrade'  THEN s.live_streak AND s.source = 'none'
          WHEN 'almost'   THEN s.source = 'paid' AND NOT s.live_streak
                               AND s.streak_alive
                               AND s.streak >= GREATEST(1, p_min_streak - 3)
          WHEN 'reengage' THEN s.source = 'paid' AND NOT s.live_streak
                               AND NOT (s.streak_alive
                                          AND s.streak >= GREATEST(1, p_min_streak - 3))
        END
  ORDER BY s.streak DESC, s.xp DESC
  LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 200), 1000));
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_conversion_targets(INT, TEXT, INT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.campaign_conversion_targets(INT, TEXT, INT) TO authenticated, service_role;
