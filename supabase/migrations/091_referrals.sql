-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 091 — Referrals
--
-- Every user gets a short code. A friend who signs up with that code and then
-- does real work — their first document upload — earns the REFERRER 7 days of
-- premium. The referee gets nothing; this is a one-sided reward by design.
--
-- Four decisions worth recording:
--
--   1. Bonus time lives in referral_accounts.bonus_pro_until, NOT in
--      profiles.current_period_end. The Flutterwave renewal webhook
--      (_handle_charge_completed) overwrites current_period_end with
--      now + 31/365 days on every charge, so bonus days added there would be
--      silently erased on the next renewal. expire_lapsed_subscriptions() (051)
--      and the read-time effective_plan() guard both key off that same column
--      plus a 3-day grace, which bonus days have no business interacting with.
--      Keeping the bonus in its own column layers it cleanly on top:
--
--          effective plan = paid plan (while its period is valid)
--                        OR 'premium' (while bonus_pro_until is in the future)
--                        OR 'free'
--
--   2. bonus_pro_until and referral_code live on a NEW TABLE rather than as
--      columns on profiles. profiles carries "Users can update own profile"
--      USING (auth.uid() = id) from 001, so a bonus column there would be
--      self-writable — a user could grant themselves premium until 2099. The
--      alternative (REVOKE UPDATE ON profiles + a column-level GRANT list) was
--      rejected: the app writes profiles from four separate places
--      (auth_provider upsert, username claim, notification prefs,
--      updateProfile), and one column omitted from that list breaks profile
--      editing silently. referral_accounts has SELECT-own and no write policy
--      at all, so RLS denies every client write by default and only
--      SECURITY DEFINER RPCs and the service role can grant days.
--
--   3. The reward fires on the referee's first UPLOAD, not on signup. Signup
--      rewards are farmable with throwaway accounts; an upload is real effort.
--      qualify_referral() is idempotent and cheap on the common path (one
--      indexed miss) because the backend calls it after every upload.
--
--   4. Attribution happens in handle_new_user() from signup metadata. With
--      "Confirm email" on there is no session at signUp() time, so the client
--      cannot write the referral itself — RLS would reject it. Same reason
--      072 moved phone/username into raw_user_meta_data.
--
-- Caps: 7 days per qualified referral, 10 rewarded per calendar month, 30
-- rewarded lifetime. Over the cap the referral stays 'qualified' and unpaid,
-- so a later month can still pay it out.
--
-- Depends on: 001 (profiles), 005 (public.is_admin), 007 (subscription_plans),
--             054/072 (handle_new_user contract), 068 (call_edge_function),
--             080 (is_service_context).
-- ─────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. referral_accounts — one row per user: their code and their bonus clock
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.referral_accounts (
  user_id         UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,

  -- The shareable code. Unique, uppercase, ambiguity-free alphabet.
  referral_code   TEXT NOT NULL UNIQUE,

  -- Premium entitlement earned from referrals. NULL = never earned any.
  -- Only grant_bonus_pro_days() and void_referral() write this.
  bonus_pro_until TIMESTAMPTZ,

  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Partial index: the "is this user's bonus live?" lookup only cares about rows
-- that have ever been granted days.
CREATE INDEX IF NOT EXISTS referral_accounts_bonus_idx
  ON public.referral_accounts (bonus_pro_until)
  WHERE bonus_pro_until IS NOT NULL;

-- ═══════════════════════════════════════════════════════════════════════════
-- 2. referrals — one row per referred account, ever
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.referrals (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  referrer_id   UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,

  -- UNIQUE is the core anti-abuse guarantee: an account can be referred
  -- exactly once, ever. No amount of retrying, re-entering a code or
  -- re-installing produces a second attribution.
  referee_id    UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,

  -- The code as actually used, snapshotted. Survives the referrer rotating it.
  referral_code TEXT NOT NULL,

  --   pending   → attributed at signup, referee has not qualified yet
  --   qualified → referee did real work, but the referrer was over their cap
  --   rewarded  → days granted, ledger row written
  --   void      → reversed by an admin
  status        TEXT NOT NULL DEFAULT 'pending'
                  CHECK (status IN ('pending', 'qualified', 'rewarded', 'void')),

  qualified_at  TIMESTAMPTZ,
  rewarded_at   TIMESTAMPTZ,
  reward_days   INTEGER,
  void_reason   TEXT,

  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT referrals_no_self CHECK (referrer_id <> referee_id)
);

CREATE INDEX IF NOT EXISTS referrals_referrer_idx
  ON public.referrals (referrer_id, status);
CREATE INDEX IF NOT EXISTS referrals_status_idx
  ON public.referrals (status, created_at DESC);
-- Drives the monthly-cap count in qualify_referral().
CREATE INDEX IF NOT EXISTS referrals_rewarded_at_idx
  ON public.referrals (referrer_id, rewarded_at)
  WHERE status = 'rewarded';

-- ═══════════════════════════════════════════════════════════════════════════
-- 3. referral_rewards — append-only ledger of every day granted or clawed back
-- ═══════════════════════════════════════════════════════════════════════════
--
-- bonus_pro_until is a running total; this is the audit trail behind it. A
-- void writes a NEGATIVE row rather than deleting the original, so the history
-- of a disputed account stays readable.

CREATE TABLE IF NOT EXISTS public.referral_rewards (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  -- SET NULL, not CASCADE: the ledger outlives the referral it came from.
  referral_id UUID REFERENCES public.referrals(id) ON DELETE SET NULL,
  days        INTEGER NOT NULL,
  reason      TEXT NOT NULL,
  granted_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS referral_rewards_user_idx
  ON public.referral_rewards (user_id, granted_at DESC);

-- ═══════════════════════════════════════════════════════════════════════════
-- 4. updated_at touch triggers
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.touch_referrals_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS referrals_set_updated_at ON public.referrals;
CREATE TRIGGER referrals_set_updated_at
  BEFORE UPDATE ON public.referrals
  FOR EACH ROW EXECUTE FUNCTION public.touch_referrals_updated_at();

DROP TRIGGER IF EXISTS referral_accounts_set_updated_at ON public.referral_accounts;
CREATE TRIGGER referral_accounts_set_updated_at
  BEFORE UPDATE ON public.referral_accounts
  FOR EACH ROW EXECUTE FUNCTION public.touch_referrals_updated_at();

-- ═══════════════════════════════════════════════════════════════════════════
-- 5. RLS
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Read-only for users, everywhere. There is deliberately NO insert/update
-- policy on any of these tables for `authenticated`: every write goes through
-- a SECURITY DEFINER RPC below, or the service role. A table with RLS enabled
-- and no matching policy denies the operation, which is exactly what we want
-- for a column that grants paid access.

ALTER TABLE public.referral_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.referrals         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.referral_rewards  ENABLE ROW LEVEL SECURITY;

-- ── referral_accounts ────────────────────────────────────────────────────────
-- Own row only. Another user's code is not secret, but their bonus clock is
-- entitlement state and has no business being world-readable the way profiles
-- is ("Users can view all profiles" USING (true), 001).
DROP POLICY IF EXISTS "Users can read own referral account" ON public.referral_accounts;
CREATE POLICY "Users can read own referral account"
  ON public.referral_accounts FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Admins can read all referral accounts" ON public.referral_accounts;
CREATE POLICY "Admins can read all referral accounts"
  ON public.referral_accounts FOR SELECT
  USING (public.is_admin());

-- ── referrals ───────────────────────────────────────────────────────────────
-- A user sees the referrals they made. They do NOT see the row where they are
-- the referee: who invited them is the referrer's business, and exposing it
-- turns the table into a "who recruited whom" graph.
DROP POLICY IF EXISTS "Users can read own referrals" ON public.referrals;
CREATE POLICY "Users can read own referrals"
  ON public.referrals FOR SELECT
  USING (auth.uid() = referrer_id);

DROP POLICY IF EXISTS "Admins can read all referrals" ON public.referrals;
CREATE POLICY "Admins can read all referrals"
  ON public.referrals FOR SELECT
  USING (public.is_admin());

DROP POLICY IF EXISTS "Admins can update referrals" ON public.referrals;
CREATE POLICY "Admins can update referrals"
  ON public.referrals FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- ── referral_rewards ────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "Users can read own reward ledger" ON public.referral_rewards;
CREATE POLICY "Users can read own reward ledger"
  ON public.referral_rewards FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Admins can read all reward ledgers" ON public.referral_rewards;
CREATE POLICY "Admins can read all reward ledgers"
  ON public.referral_rewards FOR SELECT
  USING (public.is_admin());

GRANT SELECT ON public.referral_accounts TO authenticated;
GRANT SELECT ON public.referrals         TO authenticated;
GRANT SELECT ON public.referral_rewards  TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 6. generate_referral_code / ensure_referral_account
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Same alphabet as generate_room_code() (022/026): no 0/O/1/I, so a code read
-- aloud or copied off a screenshot is unambiguous. 6 chars over 32 symbols is
-- ~1.07e9 codes — collisions are rare, and the retry loop below handles them.

CREATE OR REPLACE FUNCTION public.generate_referral_code()
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
  chars TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  code  TEXT := '';
  i     INT;
BEGIN
  FOR i IN 1..6 LOOP
    code := code || substr(chars, floor(random() * length(chars) + 1)::int, 1);
  END LOOP;
  RETURN code;
END;
$$;

-- Idempotent: returns the caller's existing code, or mints one. The ON CONFLICT
-- retry covers both races — two concurrent calls for the same user (user_id PK)
-- and two users drawing the same code (referral_code UNIQUE).
CREATE OR REPLACE FUNCTION public.ensure_referral_account(p_user UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_code    TEXT;
  v_attempt INT := 0;
BEGIN
  SELECT referral_code INTO v_code
    FROM public.referral_accounts WHERE user_id = p_user;
  IF v_code IS NOT NULL THEN
    RETURN v_code;
  END IF;

  WHILE v_attempt < 10 LOOP
    v_attempt := v_attempt + 1;

    INSERT INTO public.referral_accounts (user_id, referral_code)
    VALUES (p_user, public.generate_referral_code())
    ON CONFLICT DO NOTHING
    RETURNING referral_code INTO v_code;

    IF v_code IS NOT NULL THEN
      RETURN v_code;
    END IF;

    -- Conflict on user_id means someone else just made it — take theirs.
    SELECT referral_code INTO v_code
      FROM public.referral_accounts WHERE user_id = p_user;
    IF v_code IS NOT NULL THEN
      RETURN v_code;
    END IF;
    -- Otherwise it was a code collision: loop and draw again.
  END LOOP;

  RAISE WARNING 'ensure_referral_account: could not mint a code for % after % attempts',
    p_user, v_attempt;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.generate_referral_code() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ensure_referral_account(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ensure_referral_account(UUID) TO service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 7. Backfill codes for every existing user
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Set-based with a uniqueness retry loop: draw codes for everyone missing one,
-- insert what doesn't collide, repeat. Converges in one or two passes at any
-- realistic user count.

DO $$
DECLARE
  v_remaining INT;
  v_pass      INT := 0;
BEGIN
  LOOP
    v_pass := v_pass + 1;

    INSERT INTO public.referral_accounts (user_id, referral_code)
    SELECT p.id, public.generate_referral_code()
      FROM public.profiles p
     WHERE NOT EXISTS (
       SELECT 1 FROM public.referral_accounts ra WHERE ra.user_id = p.id
     )
    ON CONFLICT DO NOTHING;

    SELECT COUNT(*) INTO v_remaining
      FROM public.profiles p
     WHERE NOT EXISTS (
       SELECT 1 FROM public.referral_accounts ra WHERE ra.user_id = p.id
     );

    EXIT WHEN v_remaining = 0 OR v_pass >= 10;
  END LOOP;

  IF v_remaining > 0 THEN
    RAISE WARNING 'referral backfill: % profiles still without a code after % passes',
      v_remaining, v_pass;
  END IF;
END;
$$;

-- ═══════════════════════════════════════════════════════════════════════════
-- 8. attach_referral — called from handle_new_user() at signup
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Never raises on a bad code: an invalid, self-referring or duplicate code is a
-- no-op, not an error. The caller is the signup trigger, and 054's contract is
-- that nothing on that path can abort account creation.

CREATE OR REPLACE FUNCTION public.attach_referral(p_referee UUID, p_code TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_code     TEXT := upper(btrim(COALESCE(p_code, '')));
  v_referrer UUID;
BEGIN
  IF p_referee IS NULL OR v_code = '' THEN
    RETURN FALSE;
  END IF;

  SELECT user_id INTO v_referrer
    FROM public.referral_accounts
   WHERE referral_code = v_code;

  -- Unknown code, or the user typed their own.
  IF v_referrer IS NULL OR v_referrer = p_referee THEN
    RETURN FALSE;
  END IF;

  -- referee_id is UNIQUE, so a second attempt is a no-op rather than a second
  -- attribution. ON CONFLICT keeps that quiet instead of raising.
  INSERT INTO public.referrals (referrer_id, referee_id, referral_code)
  VALUES (v_referrer, p_referee, v_code)
  ON CONFLICT (referee_id) DO NOTHING;

  RETURN FOUND;
END;
$$;

REVOKE ALL ON FUNCTION public.attach_referral(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.attach_referral(UUID, TEXT) TO service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 9. grant_bonus_pro_days — the single writer of bonus_pro_until
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Stacking rule: days are appended to whichever is LATER — an existing bonus,
-- or the user's paid period. A paying subscriber's referral days therefore
-- start counting only once their paid period ends, instead of burning down
-- while they are already premium.
--
-- Also usable by support for a goodwill grant (reason 'goodwill').

CREATE OR REPLACE FUNCTION public.grant_bonus_pro_days(
  p_user        UUID,
  p_days        INTEGER,
  p_reason      TEXT,
  p_referral_id UUID DEFAULT NULL
)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_period_end TIMESTAMPTZ;
  v_new_until  TIMESTAMPTZ;
BEGIN
  IF p_user IS NULL OR p_days IS NULL OR p_days <= 0 THEN
    RETURN NULL;
  END IF;

  PERFORM public.ensure_referral_account(p_user);

  SELECT current_period_end INTO v_period_end
    FROM public.profiles WHERE id = p_user;

  UPDATE public.referral_accounts
     SET bonus_pro_until = GREATEST(
           COALESCE(bonus_pro_until, NOW()),
           COALESCE(v_period_end, NOW()),
           NOW()
         ) + (p_days || ' days')::interval
   WHERE user_id = p_user
  RETURNING bonus_pro_until INTO v_new_until;

  INSERT INTO public.referral_rewards (user_id, referral_id, days, reason)
  VALUES (p_user, p_referral_id, p_days, p_reason);

  RETURN v_new_until;
END;
$$;

REVOKE ALL ON FUNCTION public.grant_bonus_pro_days(UUID, INTEGER, TEXT, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.grant_bonus_pro_days(UUID, INTEGER, TEXT, UUID) TO service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 10. qualify_referral — called after the referee's every upload
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Idempotent and cheap: the first statement is an indexed miss for the ~100%
-- of uploads by users who were never referred or already qualified.
--
-- Caps live here as literals rather than in a config table — they are a
-- product decision that should be reviewed in a diff, not toggled silently.

CREATE OR REPLACE FUNCTION public.qualify_referral(p_referee UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  c_reward_days   CONSTANT INTEGER := 7;
  c_monthly_cap   CONSTANT INTEGER := 10;
  c_lifetime_cap  CONSTANT INTEGER := 30;

  v_referral      public.referrals%ROWTYPE;
  v_confirmed     TIMESTAMPTZ;
  v_month_count   INTEGER;
  v_life_count    INTEGER;
BEGIN
  IF p_referee IS NULL THEN
    RETURN FALSE;
  END IF;

  -- Fast path. FOR UPDATE serialises two concurrent uploads so the reward
  -- cannot be granted twice.
  SELECT * INTO v_referral
    FROM public.referrals
   WHERE referee_id = p_referee
     AND status IN ('pending', 'qualified')
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN FALSE;
  END IF;

  -- A referee who never confirmed their email is not a real signup yet.
  SELECT email_confirmed_at INTO v_confirmed
    FROM auth.users WHERE id = p_referee;
  IF v_confirmed IS NULL THEN
    RETURN FALSE;
  END IF;

  -- Mark qualification the first time through, independent of whether the
  -- referrer has cap headroom to be paid for it.
  IF v_referral.status = 'pending' THEN
    UPDATE public.referrals
       SET status = 'qualified', qualified_at = NOW()
     WHERE id = v_referral.id;
  END IF;

  SELECT COUNT(*) INTO v_month_count
    FROM public.referrals
   WHERE referrer_id = v_referral.referrer_id
     AND status = 'rewarded'
     AND rewarded_at >= date_trunc('month', NOW());

  SELECT COUNT(*) INTO v_life_count
    FROM public.referrals
   WHERE referrer_id = v_referral.referrer_id
     AND status = 'rewarded';

  -- Over cap: the row stays 'qualified' and unpaid. Next month's reset picks
  -- it up on the referee's next upload.
  IF v_month_count >= c_monthly_cap OR v_life_count >= c_lifetime_cap THEN
    RETURN FALSE;
  END IF;

  PERFORM public.grant_bonus_pro_days(
    v_referral.referrer_id, c_reward_days, 'referral', v_referral.id
  );

  UPDATE public.referrals
     SET status      = 'rewarded',
         rewarded_at = NOW(),
         reward_days = c_reward_days
   WHERE id = v_referral.id;

  -- Tell the referrer. Guarded on top of call_edge_function's own never-throw
  -- contract (068) — a dead notification must not roll back a granted reward.
  BEGIN
    PERFORM public.call_edge_function(
      'send-referral-reward',
      jsonb_build_object(
        'referrer_id', v_referral.referrer_id,
        'referee_id',  v_referral.referee_id,
        'days',        c_reward_days
      )
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'qualify_referral notification failed for %: % (%)',
      v_referral.id, SQLERRM, SQLSTATE;
  END;

  RETURN TRUE;
END;
$$;

REVOKE ALL ON FUNCTION public.qualify_referral(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.qualify_referral(UUID) TO service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 11. void_referral — admin clawback
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.void_referral(p_id UUID, p_reason TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_referral public.referrals%ROWTYPE;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_referral FROM public.referrals WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That referral no longer exists.' USING ERRCODE = 'X0001';
  END IF;

  IF v_referral.status = 'void' THEN
    RETURN;  -- Already voided; nothing to claw back twice.
  END IF;

  -- Claw the days back off the bonus clock, floored at now() so a void can
  -- never push a user's entitlement into the past and strip time they paid for.
  IF v_referral.status = 'rewarded' AND COALESCE(v_referral.reward_days, 0) > 0 THEN
    UPDATE public.referral_accounts
       SET bonus_pro_until = GREATEST(
             NOW(),
             bonus_pro_until - (v_referral.reward_days || ' days')::interval
           )
     WHERE user_id = v_referral.referrer_id
       AND bonus_pro_until IS NOT NULL;

    INSERT INTO public.referral_rewards (user_id, referral_id, days, reason)
    VALUES (v_referral.referrer_id, v_referral.id, -v_referral.reward_days, 'void');
  END IF;

  UPDATE public.referrals
     SET status = 'void', void_reason = NULLIF(btrim(COALESCE(p_reason, '')), '')
   WHERE id = p_id;
END;
$$;

REVOKE ALL ON FUNCTION public.void_referral(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.void_referral(UUID, TEXT) TO authenticated, service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 12. my_referral_summary — everything the Flutter screen needs, one round trip
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.my_referral_summary()
RETURNS TABLE (
  referral_code    TEXT,
  bonus_pro_until  TIMESTAMPTZ,
  pending_count    BIGINT,
  qualified_count  BIGINT,
  rewarded_count   BIGINT,
  days_earned      BIGINT,
  monthly_remaining INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  c_monthly_cap CONSTANT INTEGER := 10;
  v_user UUID := auth.uid();
  v_code TEXT;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'You must be signed in.' USING ERRCODE = 'X0001';
  END IF;

  -- Mints a code on first open, so nothing depends on the backfill having
  -- reached this user.
  v_code := public.ensure_referral_account(v_user);

  RETURN QUERY
  SELECT
    v_code,
    ra.bonus_pro_until,
    COUNT(r.id) FILTER (WHERE r.status = 'pending')   AS pending_count,
    COUNT(r.id) FILTER (WHERE r.status = 'qualified') AS qualified_count,
    COUNT(r.id) FILTER (WHERE r.status = 'rewarded')  AS rewarded_count,
    COALESCE(SUM(r.reward_days) FILTER (WHERE r.status = 'rewarded'), 0)::BIGINT
      AS days_earned,
    GREATEST(0, c_monthly_cap - COUNT(r.id) FILTER (
      WHERE r.status = 'rewarded' AND r.rewarded_at >= date_trunc('month', NOW())
    )::INTEGER) AS monthly_remaining
  FROM public.referral_accounts ra
  LEFT JOIN public.referrals r ON r.referrer_id = ra.user_id
  WHERE ra.user_id = v_user
  GROUP BY ra.bonus_pro_until;
END;
$$;

REVOKE ALL ON FUNCTION public.my_referral_summary() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.my_referral_summary() TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 13. admin_referral_stats — the dashboard header
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.admin_referral_stats()
RETURNS TABLE (
  total          BIGINT,
  pending        BIGINT,
  qualified      BIGINT,
  rewarded       BIGINT,
  voided         BIGINT,
  last_7_days    BIGINT,
  days_granted   BIGINT,
  active_bonuses BIGINT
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

  RETURN QUERY
  SELECT
    (SELECT COUNT(*) FROM public.referrals),
    (SELECT COUNT(*) FROM public.referrals WHERE status = 'pending'),
    (SELECT COUNT(*) FROM public.referrals WHERE status = 'qualified'),
    (SELECT COUNT(*) FROM public.referrals WHERE status = 'rewarded'),
    (SELECT COUNT(*) FROM public.referrals WHERE status = 'void'),
    (SELECT COUNT(*) FROM public.referrals WHERE created_at > NOW() - INTERVAL '7 days'),
    (SELECT COALESCE(SUM(days), 0)::BIGINT FROM public.referral_rewards),
    (SELECT COUNT(*) FROM public.referral_accounts WHERE bonus_pro_until > NOW());
END;
$$;

REVOKE ALL ON FUNCTION public.admin_referral_stats() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_referral_stats() TO authenticated, service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 14. admin_referral_leaderboard — who is inviting the most people
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Ranked in the database rather than in the dashboard: the admin page reads a
-- capped page of referrals, and a leaderboard computed from that slice would
-- silently be wrong as soon as there are more rows than the cap. Farming shows
-- up here first, so it has to be accurate.

CREATE OR REPLACE FUNCTION public.admin_referral_leaderboard(p_limit INTEGER DEFAULT 20)
RETURNS TABLE (
  referrer_id    UUID,
  display_name   TEXT,
  email          TEXT,
  rewarded_count BIGINT,
  days_earned    BIGINT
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

  RETURN QUERY
  SELECT
    p.id,
    p.display_name,
    p.email,
    COUNT(r.id)                                        AS rewarded_count,
    COALESCE(SUM(r.reward_days), 0)::BIGINT            AS days_earned
  FROM public.referrals r
  JOIN public.profiles p ON p.id = r.referrer_id
  WHERE r.status = 'rewarded'
  GROUP BY p.id, p.display_name, p.email
  -- Ordinals, not the aliases: rewarded_count and days_earned are also this
  -- function's RETURNS TABLE parameters, so plpgsql would read them here as
  -- ambiguous between a variable and a column and fail at runtime.
  ORDER BY 4 DESC, 5 DESC
  LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 20), 100));
END;
$$;

REVOKE ALL ON FUNCTION public.admin_referral_leaderboard(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_referral_leaderboard(INTEGER) TO authenticated, service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 15. handle_new_user — mint a code, then attribute the referral
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Re-declared in full (it is CREATE OR REPLACE, and 072 is the current
-- definition) with two new blocks appended. Both are INDEPENDENTLY GUARDED,
-- per 054's contract: a referral bug must never surface as
-- "Database error saving new user" on a real signup. See the 054 header for
-- the incident that established this rule.

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_username TEXT;
BEGIN
  -- ── Essential: the profile row itself. Only columns that cannot conflict. ──
  BEGIN
    INSERT INTO public.profiles (id, display_name, email, phone)
    VALUES (
      NEW.id,
      COALESCE(NEW.raw_user_meta_data->>'display_name', split_part(NEW.email, '@', 1)),
      NEW.email,
      NULLIF(NEW.raw_user_meta_data->>'phone', '')
    )
    ON CONFLICT (id) DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'handle_new_user profile insert failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  -- ── Optional: username. Isolated so a collision cannot cost the profile. ──
  BEGIN
    v_username := lower(NULLIF(trim(NEW.raw_user_meta_data->>'username'), ''));

    -- Mirror the 012 CHECK so a malformed value is skipped, not raised.
    IF v_username IS NOT NULL
       AND length(v_username) BETWEEN 3 AND 20
       AND v_username ~ '^[a-z0-9_]+$'
       AND NOT EXISTS (
         SELECT 1 FROM public.profiles p WHERE lower(p.username) = v_username
       )
    THEN
      UPDATE public.profiles
      SET username = v_username
      WHERE id = NEW.id AND username IS NULL;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- Lost race on the unique index, or anything else: the account still works,
    -- the user just picks a username later.
    RAISE WARNING 'handle_new_user username apply failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  -- ── Optional: the user's own referral code (091). ────────────────────────
  BEGIN
    PERFORM public.ensure_referral_account(NEW.id);
  EXCEPTION WHEN OTHERS THEN
    -- my_referral_summary() mints one lazily on first open, so a failure here
    -- costs nothing.
    RAISE WARNING 'handle_new_user referral code mint failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  -- ── Optional: attribute an incoming referral code (091). ─────────────────
  -- Separate from the mint above: attribution failing must not cost the user
  -- their own code, and vice versa.
  BEGIN
    IF NULLIF(btrim(COALESCE(NEW.raw_user_meta_data->>'referral_code', '')), '')
       IS NOT NULL THEN
      PERFORM public.attach_referral(
        NEW.id, NEW.raw_user_meta_data->>'referral_code'
      );
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'handle_new_user referral attach failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  RETURN NEW;
END;
$$;
