-- ============================================================
-- Migration 013: Streak Logic
-- ============================================================
-- 1. Adds missing columns used by the Flutter freeze UI
-- 2. Adds update_streak()        — call after any study session
-- 3. Adds check_streak_reset()   — call on app open
-- 4. Adds increment_streak_freeze() — call when user freezes streak
-- ============================================================

-- ── 1. Missing columns ────────────────────────────────────────────────────────

-- profiles: when the user's streak is frozen until (inclusive date)
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS streak_frozen_until DATE;

-- usage_tracking: how many freezes used this month
ALTER TABLE public.usage_tracking
  ADD COLUMN IF NOT EXISTS streak_freezes_used INTEGER NOT NULL DEFAULT 0;


-- ── 2. update_streak ──────────────────────────────────────────────────────────
-- Call this after any successful study activity (flashcard review, MCQ, etc.)
--
-- Rules:
--   • Studied today already  → no-op (idempotent)
--   • Studied yesterday      → increment streak, advance date
--   • Missed ≥1 day, frozen  → keep streak, advance date (freeze consumed gap)
--   • Missed ≥1 day, no freeze → reset to 1, advance date
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.update_streak(p_user_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today        DATE := CURRENT_DATE;
  v_streak       INTEGER;
  v_last_date    DATE;
  v_frozen_until DATE;
BEGIN
  SELECT streak, streak_last_date, streak_frozen_until
    INTO v_streak, v_last_date, v_frozen_until
    FROM public.profiles
   WHERE id = p_user_id;

  -- Already counted today — nothing to do
  IF v_last_date = v_today THEN
    RETURN;
  END IF;

  IF v_last_date IS NULL OR v_last_date = v_today - INTERVAL '1 day' THEN
    -- First study ever, or studied yesterday → increment
    UPDATE public.profiles
       SET streak          = COALESCE(v_streak, 0) + 1,
           streak_last_date = v_today
     WHERE id = p_user_id;

  ELSIF v_frozen_until IS NOT NULL AND v_frozen_until >= v_last_date + INTERVAL '1 day' THEN
    -- Missed day(s) but freeze covered the gap → keep streak, advance date
    UPDATE public.profiles
       SET streak_last_date = v_today
     WHERE id = p_user_id;

  ELSE
    -- Missed day(s) with no freeze → reset to 1
    UPDATE public.profiles
       SET streak           = 1,
           streak_last_date = v_today
     WHERE id = p_user_id;
  END IF;
END;
$$;


-- ── 3. check_streak_reset ─────────────────────────────────────────────────────
-- Call this when the app opens (before showing the streak to the user).
-- If the user missed yesterday and has no active freeze, the streak drops to 0.
-- Does NOT increment — purely defensive reset.
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.check_streak_reset(p_user_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today        DATE := CURRENT_DATE;
  v_last_date    DATE;
  v_frozen_until DATE;
BEGIN
  SELECT streak_last_date, streak_frozen_until
    INTO v_last_date, v_frozen_until
    FROM public.profiles
   WHERE id = p_user_id;

  -- No prior activity, or studied today or yesterday — no reset needed
  IF v_last_date IS NULL OR v_last_date >= v_today - INTERVAL '1 day' THEN
    RETURN;
  END IF;

  -- Missed more than 1 day — check freeze coverage
  IF v_frozen_until IS NOT NULL AND v_frozen_until >= v_last_date + INTERVAL '1 day' THEN
    -- Freeze covered the missed day — streak survives, no action
    RETURN;
  END IF;

  -- No freeze coverage — reset streak to 0
  UPDATE public.profiles
     SET streak = 0
   WHERE id = p_user_id;
END;
$$;


-- ── 4. increment_streak_freeze ────────────────────────────────────────────────
-- Call when a user activates a streak freeze for today.
-- Sets streak_frozen_until = today and increments the monthly freeze counter.
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.increment_streak_freeze(p_user_id UUID, p_month DATE)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today DATE := CURRENT_DATE;
BEGIN
  -- Mark the profile as frozen for today
  UPDATE public.profiles
     SET streak_frozen_until = v_today
   WHERE id = p_user_id;

  -- Track monthly freeze usage
  INSERT INTO public.usage_tracking (user_id, month, streak_freezes_used)
  VALUES (p_user_id, p_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    streak_freezes_used = public.usage_tracking.streak_freezes_used + 1,
    updated_at          = NOW();
END;
$$;
