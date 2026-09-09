-- ============================================================
-- Migration 089: Fix streak freeze coverage
-- ============================================================
-- Migration 013 anchored freeze coverage on `streak_last_date + 1 day`
-- instead of on the day that was actually missed. That produced three bugs:
--
--   1. A freeze activated on a day the user *had* studied (protecting
--      tomorrow) never covered anything — the streak reset anyway and the
--      freeze was still deducted from the monthly quota.
--   2. A freeze could never be activated after the fact: check_streak_reset()
--      runs on app open and had already zeroed the streak.
--   3. A single freeze covered an unbounded number of missed days, because
--      streak_last_date never advanced while the user stayed away.
--
-- It also mixed date domains: increment_streak_freeze() stamped UTC
-- CURRENT_DATE while the Flutter client reasoned in the device's local date.
--
-- This migration re-anchors coverage on "yesterday", makes a freeze protect
-- exactly one explicit day, consumes the freeze once it has been used, and
-- lets every entry point pass the client's local date.
-- ============================================================

-- ── 1. Bookkeeping for retroactive rescue ────────────────────────────────────
-- check_streak_reset() destroys the streak value when it zeroes it, so a
-- same-day freeze had nothing to restore. Remember it.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS streak_before_reset INTEGER,
  ADD COLUMN IF NOT EXISTS streak_reset_at     DATE;


-- ── 2. Helpers ───────────────────────────────────────────────────────────────

-- Resolves the effective "today" for a user. Clients pass their local date so
-- a freeze activated at 00:30 WAT is not stamped with yesterday's UTC date.
-- Clamped to +/- 1 day of the server date: that covers every real timezone
-- offset while stopping a device with a forward-set clock from farming days.
CREATE OR REPLACE FUNCTION public.streak_effective_today(p_today TEXT)
RETURNS DATE
LANGUAGE plpgsql STABLE
AS $$
DECLARE
  v_client DATE;
BEGIN
  IF p_today IS NULL OR p_today = '' THEN
    RETURN CURRENT_DATE;
  END IF;

  BEGIN
    v_client := p_today::DATE;
  EXCEPTION WHEN OTHERS THEN
    RETURN CURRENT_DATE;
  END;

  IF ABS(v_client - CURRENT_DATE) > 1 THEN
    RETURN CURRENT_DATE;
  END IF;

  RETURN v_client;
END;
$$;

-- The single source of truth for "is this streak still alive?".
--   • studied today or yesterday            → alive
--   • missed exactly one day, and that day  → alive (freeze consumed the gap)
--     is the one the freeze protects
--   • anything else                         → broken
CREATE OR REPLACE FUNCTION public.streak_is_covered(
  p_last_date    DATE,
  p_frozen_until DATE,
  p_today        DATE
)
RETURNS BOOLEAN
LANGUAGE sql IMMUTABLE
AS $$
  SELECT COALESCE(
    p_last_date IS NULL
      OR p_last_date >= p_today - 1
      OR (p_last_date = p_today - 2 AND p_frozen_until = p_today - 1),
    FALSE
  );
$$;


-- Each CREATE below drops both the pre-089 signature and its own, so this
-- migration re-runs cleanly against a database where it was already
-- applied out-of-band (CREATE FUNCTION errors on an existing signature).
-- ── 3. update_streak ─────────────────────────────────────────────────────────
-- Call after any successful study activity.
--   • Studied today already      → no-op (idempotent)
--   • First study, or yesterday  → increment
--   • Missed one frozen day      → increment and consume the freeze
--   • Anything else              → reset to 1
DROP FUNCTION IF EXISTS public.update_streak(uuid);
DROP FUNCTION IF EXISTS public.update_streak(uuid, text);

CREATE FUNCTION public.update_streak(p_user_id UUID, p_today TEXT DEFAULT NULL)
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
           streak_reset_at     = NULL
     WHERE id = p_user_id;
  END IF;
END;
$$;


-- ── 4. check_streak_reset ────────────────────────────────────────────────────
-- Call on app open, before showing the streak. Purely defensive: never
-- increments. Records the pre-reset value so a same-day freeze can undo it.
DROP FUNCTION IF EXISTS public.check_streak_reset(uuid);
DROP FUNCTION IF EXISTS public.check_streak_reset(uuid, text);

CREATE FUNCTION public.check_streak_reset(p_user_id UUID, p_today TEXT DEFAULT NULL)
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
         streak_frozen_until = CASE
                                 WHEN v_frozen_until >= v_today THEN v_frozen_until
                                 ELSE NULL
                               END
   WHERE id = p_user_id;
END;
$$;


-- ── 5. increment_streak_freeze ───────────────────────────────────────────────
-- Activates a freeze over the next day actually at risk:
--   • studied today          → protects tomorrow
--   • studied yesterday      → protects today ("survive the night")
--   • missed exactly one day → protects that day, restoring a streak that
--                              check_streak_reset() zeroed earlier today
--   • wider gap              → refuses, so the quota is not spent for nothing
--
-- Returns JSONB so the client can tell the user what happened. Re-activating
-- for a day that is already protected is a no-op and costs nothing.
DROP FUNCTION IF EXISTS public.increment_streak_freeze(uuid, text);
DROP FUNCTION IF EXISTS public.increment_streak_freeze(uuid, date);
DROP FUNCTION IF EXISTS public.increment_streak_freeze(uuid, text, text);

CREATE FUNCTION public.increment_streak_freeze(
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
         streak_reset_at     = NULL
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


-- ── 6. Repair freezes that were burned but never applied ─────────────────────
-- Users who froze on a day they had already studied got streak_frozen_until
-- stamped with that same day, which covered nothing. Roll those forward to the
-- day they were meant to protect, so an in-flight freeze is not lost.
UPDATE public.profiles
   SET streak_frozen_until = streak_last_date + 1
 WHERE streak_frozen_until IS NOT NULL
   AND streak_last_date IS NOT NULL
   AND streak_frozen_until = streak_last_date
   AND streak_last_date >= CURRENT_DATE - 1;
