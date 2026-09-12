-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 101: Restore a broken streak (paid feature)
-- ─────────────────────────────────────────────────────────────────────────────
--
-- 089 gave a freeze one retroactive power: rescue a streak that broke *today*,
-- by remembering its value in profiles.streak_before_reset. That memory is
-- deliberately short-lived — update_streak() wipes it on the next study session
-- — which makes it useless for the case users actually complain about:
--
--     "I lost my 41-day streak while I was travelling. I'm back now. Please."
--
-- By the time they say that, the 41 is gone from the database. So this
-- migration adds a second, *durable* record of the last streak the user lost,
-- one that survives studying, plus a restore_streak() RPC that sells it back
-- to them out of a monthly per-plan allowance.
--
-- Design notes:
--
--   1. Two memories, not one. streak_before_reset/streak_reset_at keep their
--      089 meaning exactly (same-day freeze rescue, cleared aggressively).
--      streak_lost_value/streak_lost_at are the durable pair. Overloading the
--      089 columns would have meant loosening the freeze rules, and those
--      rules are load-bearing.
--
--   2. The window is 48 hours from the day the break was *recorded*, not from
--      the day it happened. That is the day the user was told ("you lost your
--      41-day streak"), so it is the day their two-day clock should start. It
--      also means a user who was away for a week still gets the offer on the
--      day they come back, which is the whole point of the feature.
--
--   3. Restoring gives back the old number and keeps whatever has been built
--      since: restore = lost + current. The missed days are not awarded — a
--      streak that says 41 means 41 days of study actually happened.
--
--   4. A restore is never free and never silent: it is metered in
--      usage_tracking like uploads and freezes, and consumed once
--      (streak_lost_value is cleared), so one break can only be bought back
--      one time.
--
-- Depends on: 007 (subscription_plans, usage_tracking), 013/089 (streak
--             functions), 091 (referral_accounts), 095 (campaign_grace_days).
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. Plan allowance
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.subscription_plans
  ADD COLUMN IF NOT EXISTS streak_restores_per_month INTEGER NOT NULL DEFAULT 0;

COMMENT ON COLUMN public.subscription_plans.streak_restores_per_month IS
  'Broken streaks a plan may buy back per calendar month. 0 = locked, -1 = unlimited.';

UPDATE public.subscription_plans SET streak_restores_per_month = 0 WHERE id = 'free';
UPDATE public.subscription_plans SET streak_restores_per_month = 1 WHERE id = 'standard';
UPDATE public.subscription_plans SET streak_restores_per_month = 2 WHERE id = 'premium';


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. Usage counter
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.usage_tracking
  ADD COLUMN IF NOT EXISTS streak_restores_used INTEGER NOT NULL DEFAULT 0;


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. Durable memory of the last lost streak
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Unlike streak_before_reset, these are NOT cleared by update_streak(). They
-- are cleared only when the loss is undone (a freeze rescue), bought back (a
-- restore), or overwritten by a newer loss.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS streak_lost_value INTEGER,
  ADD COLUMN IF NOT EXISTS streak_lost_at    DATE;

COMMENT ON COLUMN public.profiles.streak_lost_value IS
  'Length of the most recent streak this user lost, kept so restore_streak() '
  'can sell it back. Survives studying, unlike streak_before_reset.';
COMMENT ON COLUMN public.profiles.streak_lost_at IS
  'Local date on which that loss was recorded — the day the user was told. '
  'The restore window is measured from here.';


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. streak_restore_window_days — one definition of "48 hours"
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Expressed in whole days because every other date in the streak system is a
-- local DATE, not a timestamp. 1 means "recorded today or yesterday".

CREATE OR REPLACE FUNCTION public.streak_restore_window_days()
RETURNS INT
LANGUAGE sql IMMUTABLE
AS $$ SELECT 1; $$;

COMMENT ON FUNCTION public.streak_restore_window_days() IS
  'How many days back a recorded streak loss stays restorable. 1 = today or '
  'yesterday, i.e. the 48-hour window. Must equal STREAK_RESTORE_WINDOW_DAYS '
  'in backend/app/services/plan_enforcement.py.';


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. streak_restore_allowance — the user's monthly allowance, by live plan
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Mirrors effective_plan() in plan_enforcement.py: a paid plan counts while it
-- is inside its post-expiry grace window (which is shorter for weekly cycles),
-- a referral bonus is a fallback and never an override, and anything else
-- falls to free. Resolving this in SQL rather than trusting the client is the
-- point — the freeze quota is only gated client-side, and a restore is worth
-- more than a freeze.

CREATE OR REPLACE FUNCTION public.streak_restore_allowance(p_user_id UUID)
RETURNS INTEGER
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan        TEXT;
  v_period_end  TIMESTAMPTZ;
  v_cycle       TEXT;
  v_bonus_until TIMESTAMPTZ;
  v_effective   TEXT;
  v_allowance   INTEGER;
BEGIN
  SELECT p.plan, p.current_period_end, COALESCE(p.billing_cycle, 'monthly'),
         r.bonus_pro_until
    INTO v_plan, v_period_end, v_cycle, v_bonus_until
    FROM public.profiles p
    LEFT JOIN public.referral_accounts r ON r.user_id = p.id
   WHERE p.id = p_user_id;

  IF NOT FOUND THEN
    RETURN 0;
  END IF;

  IF v_plan IS DISTINCT FROM 'free'
     AND (v_period_end IS NULL
          OR v_period_end >= NOW()
             - (public.campaign_grace_days(v_cycle) || ' days')::INTERVAL) THEN
    v_effective := v_plan;
  ELSIF v_bonus_until IS NOT NULL AND v_bonus_until > NOW() THEN
    -- BONUS_PLAN in plan_enforcement.py
    v_effective := 'premium';
  ELSE
    v_effective := 'free';
  END IF;

  SELECT streak_restores_per_month INTO v_allowance
    FROM public.subscription_plans
   WHERE id = v_effective;

  RETURN COALESCE(v_allowance, 0);
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 6. check_streak_reset — also record the loss durably
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Body is 089's, with the durable pair written alongside the 089 pair. Signature
-- is unchanged, so CREATE OR REPLACE is safe.

CREATE OR REPLACE FUNCTION public.check_streak_reset(p_user_id UUID, p_today TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today        DATE := public.streak_effective_today(p_today);
  v_streak       INTEGER;
  v_last_date    DATE;
  v_frozen_until DATE;
BEGIN
  SELECT streak, streak_last_date, streak_frozen_until
    INTO v_streak, v_last_date, v_frozen_until
    FROM public.profiles
   WHERE id = p_user_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  IF public.streak_is_covered(v_last_date, v_frozen_until, v_today) THEN
    -- Alive. Drop a freeze that can no longer protect anything.
    IF v_frozen_until IS NOT NULL AND v_frozen_until < v_today - 1 THEN
      UPDATE public.profiles
         SET streak_frozen_until = NULL
       WHERE id = p_user_id;
    END IF;
    RETURN;
  END IF;

  IF COALESCE(v_streak, 0) = 0 THEN
    RETURN;
  END IF;

  UPDATE public.profiles
     SET streak              = 0,
         streak_before_reset = v_streak,
         streak_reset_at     = v_today,
         streak_lost_value   = v_streak,
         streak_lost_at      = v_today,
         streak_frozen_until = CASE
                                 WHEN v_frozen_until >= v_today THEN v_frozen_until
                                 ELSE NULL
                               END
   WHERE id = p_user_id;
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 7. update_streak — record losses it discovers on its own
-- ═══════════════════════════════════════════════════════════════════════════
--
-- The ELSE branch is the path where a streak dies without check_streak_reset()
-- ever seeing it: a user who never opened the app but synced an offline
-- session, or whose first action after a gap is a study session. That loss was
-- previously unrecoverable and unrecorded.
--
-- The guard matters: when check_streak_reset() has already zeroed the streak,
-- v_streak is 0 here and the durable pair is already correct. Writing 0 over it
-- would erase exactly the number we are trying to keep.
--
-- The two surviving branches keep clearing the 089 pair and leave the durable
-- pair alone — that is the whole difference between them.

CREATE OR REPLACE FUNCTION public.update_streak(p_user_id UUID, p_today TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today        DATE := public.streak_effective_today(p_today);
  v_streak       INTEGER;
  v_last_date    DATE;
  v_frozen_until DATE;
BEGIN
  SELECT streak, streak_last_date, streak_frozen_until
    INTO v_streak, v_last_date, v_frozen_until
    FROM public.profiles
   WHERE id = p_user_id
     FOR UPDATE;

  IF NOT FOUND OR v_last_date = v_today THEN
    RETURN;
  END IF;

  IF v_last_date IS NULL OR v_last_date = v_today - 1 THEN
    -- First study ever, or studied yesterday
    UPDATE public.profiles
       SET streak              = COALESCE(v_streak, 0) + 1,
           streak_last_date    = v_today,
           streak_before_reset = NULL,
           streak_reset_at     = NULL
     WHERE id = p_user_id;

  ELSIF v_last_date = v_today - 2 AND v_frozen_until = v_today - 1 THEN
    -- The single missed day was frozen: the chain holds and this study counts.
    -- The freeze is spent, so clear it rather than letting it cover forever.
    UPDATE public.profiles
       SET streak              = COALESCE(v_streak, 0) + 1,
           streak_last_date    = v_today,
           streak_frozen_until = NULL,
           streak_before_reset = NULL,
           streak_reset_at     = NULL
     WHERE id = p_user_id;

  ELSE
    -- Gap too wide, or unprotected: start over. Keep a freeze that still
    -- protects a day in the future, drop one that has gone stale.
    UPDATE public.profiles
       SET streak              = 1,
           streak_last_date    = v_today,
           streak_frozen_until = CASE
                                   WHEN v_frozen_until >= v_today THEN v_frozen_until
                                   ELSE NULL
                                 END,
           streak_before_reset = NULL,
           streak_reset_at     = NULL,
           streak_lost_value   = CASE
                                   WHEN COALESCE(v_streak, 0) > 0 THEN v_streak
                                   ELSE streak_lost_value
                                 END,
           streak_lost_at      = CASE
                                   WHEN COALESCE(v_streak, 0) > 0 THEN v_today
                                   ELSE streak_lost_at
                                 END
     WHERE id = p_user_id;
  END IF;
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 8. increment_streak_freeze — a rescue undoes the loss
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Body is 089's with one addition: when a retroactive freeze pulls the streak
-- back, the durable record is cleared too. Without this the user could rescue
-- a streak with a freeze and then sell the same break back to themselves with
-- a restore, banking the number twice.

CREATE OR REPLACE FUNCTION public.increment_streak_freeze(
  p_user_id UUID,
  p_month   TEXT,
  p_today   TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today        DATE := public.streak_effective_today(p_today);
  v_month        DATE;
  v_streak       INTEGER;
  v_last_date    DATE;
  v_frozen_until DATE;
  v_before_reset INTEGER;
  v_reset_at     DATE;
  v_protect      DATE;
  v_restored     INTEGER := NULL;
  v_can_restore  BOOLEAN;
BEGIN
  BEGIN
    v_month := p_month::DATE;
  EXCEPTION WHEN OTHERS THEN
    v_month := date_trunc('month', v_today)::DATE;
  END;
  v_month := date_trunc('month', v_month)::DATE;

  SELECT streak, streak_last_date, streak_frozen_until,
         streak_before_reset, streak_reset_at
    INTO v_streak, v_last_date, v_frozen_until, v_before_reset, v_reset_at
    FROM public.profiles
   WHERE id = p_user_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'profile_not_found');
  END IF;

  -- Was the streak zeroed earlier today, and do we still know its value?
  v_can_restore := COALESCE(v_reset_at = v_today, FALSE)
                   AND COALESCE(v_before_reset, 0) > 0;

  -- Nothing to protect yet — don't spend a freeze on an empty streak.
  IF v_last_date IS NULL
     OR (COALESCE(v_streak, 0) = 0 AND NOT v_can_restore) THEN
    IF v_last_date IS NULL OR v_last_date >= v_today - 1 THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'no_streak');
    END IF;
  END IF;

  -- Which day is this freeze for?
  IF v_last_date = v_today THEN
    v_protect := v_today + 1;          -- nothing at risk today
  ELSIF v_last_date = v_today - 1 THEN
    v_protect := v_today;              -- today is the day that would break it
  ELSIF v_last_date = v_today - 2 THEN
    v_protect := v_today - 1;          -- retroactive: rescue yesterday's miss
    IF COALESCE(v_streak, 0) = 0 AND NOT v_can_restore THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'streak_already_broken');
    END IF;
  ELSE
    RETURN jsonb_build_object('ok', false, 'reason', 'streak_already_broken');
  END IF;

  -- Already covered — don't charge a second freeze for the same day. The test
  -- is exact equality, not >=: a freeze standing for tomorrow does nothing for
  -- a streak that breaks tonight, and one standing for today does not cover
  -- the day we are retroactively rescuing.
  IF v_frozen_until = v_protect THEN
    RETURN jsonb_build_object(
      'ok', true,
      'already_active', true,
      'protected_day', v_frozen_until
    );
  END IF;

  IF COALESCE(v_streak, 0) = 0 AND v_can_restore THEN
    v_restored := v_before_reset;
  END IF;

  UPDATE public.profiles
     SET streak_frozen_until = v_protect,
         streak              = COALESCE(v_restored, streak),
         streak_before_reset = NULL,
         streak_reset_at     = NULL,
         -- The loss has been undone; it is no longer for sale.
         streak_lost_value   = CASE WHEN v_restored IS NOT NULL
                                    THEN NULL ELSE streak_lost_value END,
         streak_lost_at      = CASE WHEN v_restored IS NOT NULL
                                    THEN NULL ELSE streak_lost_at END
   WHERE id = p_user_id;

  INSERT INTO public.usage_tracking (user_id, month, streak_freezes_used)
  VALUES (p_user_id, v_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    streak_freezes_used = public.usage_tracking.streak_freezes_used + 1,
    updated_at          = NOW();

  RETURN jsonb_build_object(
    'ok', true,
    'already_active', false,
    'protected_day', v_protect,
    'restored_streak', v_restored
  );
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 9. streak_restore_status — everything the client needs, in one trip
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Read-only. Returns the same refusal reasons restore_streak() would, so the
-- sheet can explain itself without having to attempt the write first.

CREATE OR REPLACE FUNCTION public.streak_restore_status(
  p_user_id UUID,
  p_today   TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today      DATE := public.streak_effective_today(p_today);
  v_month      DATE := date_trunc('month', v_today)::DATE;
  v_allowance  INTEGER;
  v_used       INTEGER;
  v_remaining  INTEGER;
  v_streak     INTEGER;
  v_lost       INTEGER;
  v_lost_at    DATE;
  v_last_date  DATE;
  v_before     INTEGER;
  v_reset_at   DATE;
  v_freeze_ok  BOOLEAN;
  v_reason     TEXT := NULL;
BEGIN
  IF auth.uid() IS NOT NULL AND auth.uid() <> p_user_id THEN
    RETURN jsonb_build_object('can_restore', false, 'reason', 'forbidden');
  END IF;

  SELECT streak, streak_lost_value, streak_lost_at,
         streak_last_date, streak_before_reset, streak_reset_at
    INTO v_streak, v_lost, v_lost_at,
         v_last_date, v_before, v_reset_at
    FROM public.profiles
   WHERE id = p_user_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('can_restore', false, 'reason', 'profile_not_found');
  END IF;

  v_allowance := public.streak_restore_allowance(p_user_id);

  SELECT COALESCE(streak_restores_used, 0) INTO v_used
    FROM public.usage_tracking
   WHERE user_id = p_user_id AND month = v_month;
  v_used := COALESCE(v_used, 0);

  v_remaining := CASE WHEN v_allowance < 0 THEN -1
                      ELSE GREATEST(v_allowance - v_used, 0) END;

  v_freeze_ok := COALESCE(
    v_last_date = v_today - 2
      AND v_reset_at = v_today
      AND COALESCE(v_before, 0) > 0,
    FALSE
  );

  IF COALESCE(v_lost, 0) <= 0 THEN
    v_reason := 'nothing_to_restore';
  ELSIF v_lost_at IS NULL
        OR v_lost_at < v_today - public.streak_restore_window_days() THEN
    v_reason := 'restore_window_passed';
  ELSIF v_allowance = 0 THEN
    v_reason := 'restore_locked';
  ELSIF v_remaining = 0 THEN
    v_reason := 'no_restores_left';
  END IF;

  RETURN jsonb_build_object(
    'can_restore',   v_reason IS NULL,
    'reason',        v_reason,
    'allowance',     v_allowance,
    'used',          v_used,
    'remaining',     v_remaining,
    'lost_streak',   v_lost,
    'lost_at',       v_lost_at,
    'current_streak', COALESCE(v_streak, 0),
    -- What the streak would read after restoring: the old chain plus whatever
    -- has been rebuilt since the break.
    'restored_to',   CASE WHEN COALESCE(v_lost, 0) > 0
                          THEN COALESCE(v_lost, 0) + COALESCE(v_streak, 0)
                          ELSE NULL END,
    'expires_on',    CASE WHEN v_lost_at IS NULL THEN NULL
                          ELSE v_lost_at + public.streak_restore_window_days() END,
    -- Would a freeze rescue this same break? Those are the exact conditions
    -- increment_streak_freeze() checks for its retroactive branch. When they
    -- hold, the client should offer the freeze first: it is the cheaper tool,
    -- and selling a restore to someone who already has a free fix is the kind
    -- of thing users remember.
    'freeze_would_cover', v_freeze_ok
  );
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 10. restore_streak — buy the broken chain back
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Refusals happen before anything is spent, in the same order as
-- streak_restore_status(): what is on offer first, then whether the user may
-- take it. A user with no restores left should be told "you're out", not
-- "there's nothing to restore".
--
-- The streak_last_date fiction is the part worth reading twice. When the user
-- has not studied since the break, their last real study day is at least two
-- days back, so a restored streak would be judged dead by the very next
-- check_streak_reset(). Moving the date to yesterday makes the chain
-- continuous *and* keeps the obligation real: study today and it continues,
-- skip today and it breaks again tonight. Nobody buys a streak they can then
-- ignore.

CREATE OR REPLACE FUNCTION public.restore_streak(
  p_user_id UUID,
  p_today   TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today      DATE := public.streak_effective_today(p_today);
  v_month      DATE := date_trunc('month', v_today)::DATE;
  v_allowance  INTEGER;
  v_used       INTEGER;
  v_streak     INTEGER;
  v_last_date  DATE;
  v_lost       INTEGER;
  v_lost_at    DATE;
  v_new_streak INTEGER;
  v_new_last   DATE;
BEGIN
  -- A restore spends a real allowance, so it may only be spent on yourself.
  -- auth.uid() is NULL for service_role, which keeps backend callers working.
  IF auth.uid() IS NOT NULL AND auth.uid() <> p_user_id THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;

  SELECT streak, streak_last_date, streak_lost_value, streak_lost_at
    INTO v_streak, v_last_date, v_lost, v_lost_at
    FROM public.profiles
   WHERE id = p_user_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'profile_not_found');
  END IF;

  IF COALESCE(v_lost, 0) <= 0 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'nothing_to_restore');
  END IF;

  IF v_lost_at IS NULL
     OR v_lost_at < v_today - public.streak_restore_window_days() THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'restore_window_passed');
  END IF;

  v_allowance := public.streak_restore_allowance(p_user_id);
  IF v_allowance = 0 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'restore_locked');
  END IF;

  SELECT COALESCE(streak_restores_used, 0) INTO v_used
    FROM public.usage_tracking
   WHERE user_id = p_user_id AND month = v_month;
  v_used := COALESCE(v_used, 0);

  IF v_allowance > 0 AND v_used >= v_allowance THEN
    RETURN jsonb_build_object(
      'ok', false,
      'reason', 'no_restores_left',
      'allowance', v_allowance,
      'used', v_used
    );
  END IF;

  -- The old chain, plus anything rebuilt since the break. Never the missed days.
  v_new_streak := v_lost + COALESCE(v_streak, 0);

  -- Only invent a date when the user has not studied since the break; if they
  -- have, streak_last_date is already honest and must be left alone.
  v_new_last := CASE
                  WHEN v_last_date IS NULL OR v_last_date < v_today - 1
                    THEN v_today - 1
                  ELSE v_last_date
                END;

  UPDATE public.profiles
     SET streak              = v_new_streak,
         streak_last_date    = v_new_last,
         streak_lost_value   = NULL,
         streak_lost_at      = NULL,
         streak_before_reset = NULL,
         streak_reset_at     = NULL
   WHERE id = p_user_id;

  INSERT INTO public.usage_tracking (user_id, month, streak_restores_used)
  VALUES (p_user_id, v_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    streak_restores_used = public.usage_tracking.streak_restores_used + 1,
    updated_at           = NOW();

  RETURN jsonb_build_object(
    'ok',              true,
    'restored_streak', v_new_streak,
    'lost_streak',     v_lost,
    'kept_streak',     COALESCE(v_streak, 0),
    'allowance',       v_allowance,
    'used',            v_used + 1,
    'remaining',       CASE WHEN v_allowance < 0 THEN -1
                            ELSE GREATEST(v_allowance - v_used - 1, 0) END,
    -- True when the restored chain still needs today's session to survive the
    -- night, which is every case except "already studied today".
    'needs_study_today', v_new_last < v_today
  );
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 11. Grants
-- ═══════════════════════════════════════════════════════════════════════════

REVOKE ALL ON FUNCTION public.streak_restore_window_days() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.streak_restore_allowance(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.streak_restore_status(UUID, TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.restore_streak(UUID, TEXT) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.streak_restore_window_days() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.streak_restore_allowance(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.streak_restore_status(UUID, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_streak(UUID, TEXT) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 12. Backfill: today's losses are already on offer
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Users whose streak broke within the window before this migration landed have
-- a usable streak_before_reset from 089. Seed the durable pair from it so the
-- feature has something to offer on day one instead of staying empty until the
-- next person breaks a streak.

UPDATE public.profiles
   SET streak_lost_value = streak_before_reset,
       streak_lost_at    = streak_reset_at
 WHERE streak_lost_value IS NULL
   AND COALESCE(streak_before_reset, 0) > 0
   AND streak_reset_at IS NOT NULL
   AND streak_reset_at >= CURRENT_DATE - 1;
