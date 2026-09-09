-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 092 — Weekly campaign eligibility
--
-- The weekly ₦10,000 quiz: to enter, a user must be (a) a paying subscriber and
-- (b) carrying a live study streak of at least 7 days. This migration is the
-- read side of that gate — who qualifies right now, who is one condition away,
-- and enough integrity signal to defend a payout.
--
-- Six decisions worth recording:
--
--   1. "Paid" is resolved the way plan_enforcement.effective_plan() resolves it
--      (backend/app/services/plan_enforcement.py), NOT as plan <> 'free'. A live
--      period plus the 3-day grace is the test, and plan_status is deliberately
--      not part of it: a 'cancelled' plan whose period is still running keeps
--      its access, so it keeps its entry too. The grace MUST stay equal to
--      SUBSCRIPTION_GRACE there and to the 3 days in expire_lapsed_subscriptions()
--      (051), or the dashboard and the app will disagree about who is paid.
--
--   2. A live plan is not proof of payment, so eligibility keys off a
--      plan_source, not a boolean. profiles carries no record of how a plan was
--      acquired, and three routes produce an indistinguishable 'active' row:
--      a Flutterwave/Play charge, an admin comp (the admin plan override at
--      admin/src/app/api/admin/users/[userId]/plan/route.ts writes plan_upgraded
--      with metadata.admin_override), and a 7-day Premium trial. Referral bonus
--      days (091) are a fourth, sitting outside profiles entirely. Prize money
--      makes that distinction expensive, so campaign_plan_source() separates
--      them into 'paid' | 'trial' | 'comped' | 'bonus' | 'none' and the default
--      p_sources is ARRAY['paid'] — charged subscribers only.
--
--      The trial exclusion is not fussiness. Premium's trial is 7 days and the
--      streak requirement is 7 days: those numbers are identical, so without
--      this a user could trial, qualify, win, and cancel before the first charge.
--
--   3. A streak has to be LIVE, not merely large. profiles.streak is only
--      corrected when the user acts — update_streak() and check_streak_reset()
--      (013) are called from the app, and nothing sweeps idle rows — so a row
--      can still read streak = 30 months after the user stopped. Every function
--      here demands streak_last_date >= CURRENT_DATE - 1 (studied today or
--      yesterday) on top of the streak length. Without that clause the eligible
--      list fills with ghosts who cannot be paid.
--
--   4. active_days_7d is advisory, never a gate. Premium has unlimited streak
--      freezes (007) and a freeze preserves a streak across a day with no study
--      at all (013), so a 7-day streak can contain very little studying. This
--      column counts distinct days with a real study-feature event in the last
--      7 as an independent second opinion, and freeze_active flags a streak
--      currently propped up by one. Both are surfaced so a human can look before
--      paying; neither disqualifies anyone automatically, because the promise
--      made to users is "7-day streak" and the promise is what must be honoured.
--
--      Their day boundary is UTC while streak_last_date follows the session
--      timezone, so a ±1 disagreement at the edges is expected and harmless for
--      an advisory number.
--
--   5. Banned users are filtered out in SQL rather than left to the UI. This
--      list feeds a cash payout; the one rule that must not depend on a
--      forgotten filter in a React component belongs at the bottom.
--
--   6. Every function is admin-gated and read-only. SECURITY DEFINER is needed
--      to read across all profiles and billing_events, so each one re-checks
--      is_admin() OR is_service_context() — the same contract as 086 and 091,
--      covering both a signed-in admin session and a service-role call from a
--      server component where auth.uid() is NULL.
--
-- Depends on: 001 (profiles), 005 (is_admin), 007 (billing columns, billing_events),
--             013 (streak columns), 036 (feature_events), 057 (quiz_attempts),
--             080 (is_service_context), 091 (referral_accounts).
-- ─────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. Index — the live-streak lookup every function here starts from
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Partial on streak > 0 because the rows that matter are a small minority and
-- the write cost lands on update_streak(), which touches a row at most once per
-- user per day.

CREATE INDEX IF NOT EXISTS idx_profiles_live_streak
  ON public.profiles (streak_last_date DESC, streak DESC)
  WHERE streak > 0;


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. campaign_plan_source — how did this user get the plan they are on?
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Returns, in priority order:
--   'paid'   — live paid period, not trialing, with a real charge on record
--   'trial'  — live paid period, plan_status = 'trialing'
--   'comped' — live paid period with no charge on record (admin grant, or a
--              payer whose billing_events predate this bookkeeping)
--   'bonus'  — no live paid period, but referral bonus days are still running
--   'none'   — free
--
-- Mirrors effective_plan()'s ordering: a live paid plan always outranks bonus
-- days, so a subscriber is never reported as a bonus user.

CREATE OR REPLACE FUNCTION public.campaign_plan_source(
  p_plan         TEXT,
  p_plan_status  TEXT,
  p_period_end   TIMESTAMPTZ,
  p_has_payment  BOOLEAN,
  p_bonus_until  TIMESTAMPTZ
)
RETURNS TEXT
LANGUAGE sql
STABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_plan IS DISTINCT FROM 'free'
     AND (p_period_end IS NULL OR p_period_end >= NOW() - INTERVAL '3 days')
    THEN CASE
           WHEN p_plan_status = 'trialing'      THEN 'trial'
           WHEN COALESCE(p_has_payment, FALSE)  THEN 'paid'
           ELSE 'comped'
         END
    WHEN p_bonus_until IS NOT NULL AND p_bonus_until > NOW() THEN 'bonus'
    ELSE 'none'
  END;
$$;

REVOKE ALL ON FUNCTION public.campaign_plan_source(TEXT, TEXT, TIMESTAMPTZ, BOOLEAN, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.campaign_plan_source(TEXT, TEXT, TIMESTAMPTZ, BOOLEAN, TIMESTAMPTZ) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. campaign_has_paid — has real money ever reached us for this user?
-- ═══════════════════════════════════════════════════════════════════════════
--
-- A charge is recognised by its evidence, not by its event_type alone, because
-- the same event_type is written by all three grant routes. Evidence is any of:
-- a positive amount, a Flutterwave transaction id, or Google Play as the source
-- (Play purchases are recorded without an amount — the price lives with Google).
-- metadata.admin_override is excluded outright: that is the admin comp path.

CREATE OR REPLACE FUNCTION public.campaign_has_paid(p_user UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.billing_events be
    WHERE be.user_id = p_user
      AND be.event_type IN (
            'subscription_created',
            'subscription_renewed',
            'plan_upgraded',
            'plan_downgraded',
            'payment_success'
          )
      AND COALESCE((be.metadata ->> 'admin_override')::BOOLEAN, FALSE) = FALSE
      AND (
            COALESCE(be.amount, 0) > 0
         OR be.flw_tx_id IS NOT NULL
         OR be.metadata ->> 'source' = 'google_play'
          )
  );
$$;

REVOKE ALL ON FUNCTION public.campaign_has_paid(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.campaign_has_paid(UUID) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. Study features — what counts as "studying" for the advisory columns
-- ═══════════════════════════════════════════════════════════════════════════
--
-- The feature_events vocabulary from 036 minus home / profile / social, which
-- record navigation rather than work. Deliberately narrower than the streak's
-- own definition: this column exists to disagree with the streak when the
-- streak was earned cheaply, so it has to measure something stricter.

CREATE OR REPLACE FUNCTION public.campaign_study_features()
RETURNS TEXT[]
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT ARRAY[
    'practice', 'flashcards', 'mcq', 'fill_blank',
    'summary', 'chat', 'challenge', 'quiz_room'
  ];
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. campaign_eligible_users — the entry list
-- ═══════════════════════════════════════════════════════════════════════════
--
-- p_min_streak  how many consecutive days qualify (7 for the weekly quiz)
-- p_sources     which plan sources may enter. Defaults to charged subscribers
--               only; pass a wider array to inspect who else is close.
--
-- Ordered by streak then XP so the top of the list is the strongest entrant,
-- but ordering carries no prize meaning — the quiz decides the winner.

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
    -- Narrow to live streaks first; everything below joins against this.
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
             ra.bonus_pro_until
           ) AS source
  ) src
  WHERE src.source = ANY (p_sources)
  ORDER BY l.streak DESC, l.xp DESC, l.created_at ASC;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_eligible_users(INT, TEXT[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.campaign_eligible_users(INT, TEXT[]) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 6. campaign_eligibility_stats — the dashboard header
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Counts the entry list and, next to it, the pools the campaign is meant to
-- move people out of. The two that matter commercially are upgrade_pool (free
-- users already studying daily — they need only a subscription to qualify, so
-- this is the warmest upgrade list the product can produce) and almost_pool
-- (subscribers whose streak is alive but short — they need only to keep going).
--
-- The base set is narrowed to plan <> 'free' OR streak > 0: a free user with no
-- streak belongs to none of these pools and costs nothing to skip.

CREATE OR REPLACE FUNCTION public.campaign_eligibility_stats(
  p_min_streak INT DEFAULT 7
)
RETURNS TABLE (
  eligible           BIGINT,
  eligible_at_risk   BIGINT,
  paying_subscribers BIGINT,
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
    SELECT p.id, p.plan, p.plan_status, p.current_period_end,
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
        public.campaign_has_paid(b.id), b.bonus_pro_until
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


-- ═══════════════════════════════════════════════════════════════════════════
-- 7. campaign_conversion_targets — who to talk to, and about what
-- ═══════════════════════════════════════════════════════════════════════════
--
-- The three pools above as addressable lists:
--
--   'upgrade'  free, already studying daily, streak already long enough —
--              subscribing is the only thing between them and the prize
--   'almost'   subscribers whose streak is alive but short of the bar —
--              days_to_qualify says exactly how many more days
--   'reengage' subscribers whose streak is dead or barely started — paying
--              and not showing up, which is the churn that costs most
--
-- days_to_qualify is NULL for 'reengage', where the streak has to restart from
-- zero and the honest answer is the full p_min_streak.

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
           p.plan, p.plan_status, p.current_period_end, p.streak,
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
        public.campaign_has_paid(b.id), b.bonus_pro_until
      ) AS source,
      (b.streak_last_date >= CURRENT_DATE - 1)     AS streak_alive,
      (b.streak >= p_min_streak
         AND b.streak_last_date >= CURRENT_DATE - 1) AS live_streak
    FROM base b
  )
  SELECT
    s.id, s.display_name, s.username, s.email, s.phone, s.avatar_url,
    s.plan, s.source, s.streak, s.streak_last_date,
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
