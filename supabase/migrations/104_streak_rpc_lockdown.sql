-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 104: Lock down the three pre-101 streak RPCs
-- ─────────────────────────────────────────────────────────────────────────────
--
-- Found while verifying 103 against production with the app's public anon key.
-- 103 closed the hole 101 opened; this closes three older ones that predate it.
--
-- update_streak(), check_streak_reset() and increment_streak_freeze() date from
-- 013/089, neither of which contains a single REVOKE. So all three still carry
-- Postgres' default GRANT EXECUTE TO PUBLIC, on top of Supabase's default
-- grants to anon and authenticated. Verified live: update_streak returned 204
-- to an unauthenticated caller passing an arbitrary user id.
--
-- Two distinct problems, and the grant fix only solves the first:
--
--   1. anon can call them at all. Revoking PUBLIC and anon settles that.
--      Note 103's `REVOKE ... FROM anon` was not enough on its own — anon
--      inherits EXECUTE through the PUBLIC grant, so PUBLIC has to go too.
--      That is why increment_streak_freeze still answered anon after 103.
--
--   2. Every one of them takes p_user_id and acts on whoever it names.
--      `authenticated` legitimately needs EXECUTE, so no grant can stop one
--      logged-in user passing another user's id — inflating a rival's streak,
--      resetting it, or burning their monthly freeze. Only an in-body check
--      fixes that, which is what streak_rpc_caller_allowed() (103) is for.
--
-- apply_session_completion() (100) is the pattern the rest should have
-- followed: it takes no p_user_id at all and reads auth.uid() itself, so there
-- is nothing to forge. These three cannot adopt that shape without breaking the
-- service_role callers in the backend (flashcards.py), so they get the guard
-- instead.
--
-- The bodies below are 101's, reproduced mechanically with only the guard
-- inserted after the outer BEGIN. No other logic is changed.
--
-- Depends on: 101, 103.
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. Guarded redefinitions
-- ═══════════════════════════════════════════════════════════════════════════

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
  IF NOT public.streak_rpc_caller_allowed(p_user_id) THEN
    RAISE EXCEPTION 'Not allowed to act on another user''s streak.'
      USING ERRCODE = '42501';
  END IF;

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
  IF NOT public.streak_rpc_caller_allowed(p_user_id) THEN
    RAISE EXCEPTION 'Not allowed to act on another user''s streak.'
      USING ERRCODE = '42501';
  END IF;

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
  IF NOT public.streak_rpc_caller_allowed(p_user_id) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;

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
-- 2. Grants
-- ═══════════════════════════════════════════════════════════════════════════
--
-- PUBLIC first, then anon: anon holds EXECUTE both directly (Supabase default
-- privileges) and by inheritance from PUBLIC, and both have to be removed.

REVOKE ALL ON FUNCTION public.update_streak(UUID, TEXT)                    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.check_streak_reset(UUID, TEXT)               FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.increment_streak_freeze(UUID, TEXT, TEXT)    FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.update_streak(UUID, TEXT)                 TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_streak_reset(UUID, TEXT)            TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.increment_streak_freeze(UUID, TEXT, TEXT) TO authenticated, service_role;

-- 103 revoked these from anon but left the PUBLIC grant that 101 had already
-- removed; re-stated here so one migration describes the whole intended ACL.
REVOKE ALL ON FUNCTION public.streak_restore_allowance(UUID)      FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.streak_restore_window_days()        FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.streak_restore_allowance(UUID)   TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.streak_restore_window_days()     TO authenticated, service_role;
