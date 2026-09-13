-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 103: Close the anon hole in the streak RPCs
-- ─────────────────────────────────────────────────────────────────────────────
--
-- 101 tried to lock its RPCs down with:
--
--     REVOKE ALL ON FUNCTION ... FROM PUBLIC;
--     GRANT EXECUTE ON FUNCTION ... TO authenticated, service_role;
--
-- That does not do what it looks like it does. Supabase ships
--
--     ALTER DEFAULT PRIVILEGES IN SCHEMA public
--       GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
--
-- so every new function in public is granted to `anon` *directly*, as its own
-- role. Revoking from PUBLIC removes only the PUBLIC pseudo-role grant and
-- leaves the direct one standing. anon kept EXECUTE on all four functions.
--
-- On its own that would merely be a read leak. It was worse, because 101's
-- caller guard was written as:
--
--     IF auth.uid() IS NOT NULL AND auth.uid() <> p_user_id THEN ... forbidden
--
-- The intent was "service_role has no uid, so let the backend through". But
-- anon has no uid either. The guard could not tell them apart, so it waved anon
-- through on the same branch — and these are SECURITY DEFINER functions that
-- write to another user's profile.
--
-- Net effect, verified against production with the app's public anon key:
-- anyone holding that key (it ships inside the Flutter binary) could call
-- restore_streak() with any user's id and spend that user's monthly restore, or
-- hand them a streak they never earned.
--
-- Two fixes, because either alone is fragile:
--
--   1. Revoke from anon explicitly. This is the fix that bites today.
--   2. Make the in-body guard prove the caller rather than infer it from a
--      NULL. A future DROP + CREATE of any of these functions re-applies the
--      default privileges and silently re-opens the grant; the guard is what
--      survives that.
--
-- Depends on: 101.
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. streak_rpc_caller_allowed — one definition of "may act on this user"
-- ═══════════════════════════════════════════════════════════════════════════
--
-- True only for the user acting on themselves, or for service_role acting on
-- anyone. auth.role() reads the JWT role claim, so it distinguishes the three
-- callers that auth.uid() alone cannot: 'anon', 'authenticated', 'service_role'.

CREATE OR REPLACE FUNCTION public.streak_rpc_caller_allowed(p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE
SET search_path = public
AS $$
  SELECT COALESCE(auth.role() = 'service_role', FALSE)
      OR (auth.uid() IS NOT NULL AND auth.uid() = p_user_id);
$$;

COMMENT ON FUNCTION public.streak_rpc_caller_allowed(UUID) IS
  'Authorisation gate for the streak RPCs. Deliberately fails closed on a NULL '
  'auth.uid(): anon and service_role both present one, and only the latter may '
  'act on somebody else. See migration 103.';


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. Revoke the grant Supabase made on our behalf
-- ═══════════════════════════════════════════════════════════════════════════
--
-- increment_streak_freeze is in this list even though it predates 101 and has
-- no in-body guard at all: anon could already spend any user's monthly freeze
-- the same way. That is a pre-existing hole, closed here at the grant level.
-- Its body still trusts whatever id it is handed, so it should get the same
-- treatment as the functions below next time it is touched.

REVOKE EXECUTE ON FUNCTION public.streak_restore_window_days()          FROM anon;
REVOKE EXECUTE ON FUNCTION public.streak_restore_allowance(UUID)        FROM anon;
REVOKE EXECUTE ON FUNCTION public.streak_restore_status(UUID, TEXT)     FROM anon;
REVOKE EXECUTE ON FUNCTION public.restore_streak(UUID, TEXT)            FROM anon;
REVOKE EXECUTE ON FUNCTION public.increment_streak_freeze(UUID, TEXT, TEXT) FROM anon;

REVOKE EXECUTE ON FUNCTION public.streak_rpc_caller_allowed(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.streak_rpc_caller_allowed(UUID) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. streak_restore_status — prove the caller
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Body is 101's verbatim apart from the guard on the first line.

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
  IF NOT public.streak_rpc_caller_allowed(p_user_id) THEN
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
    'restored_to',   CASE WHEN COALESCE(v_lost, 0) > 0
                          THEN COALESCE(v_lost, 0) + COALESCE(v_streak, 0)
                          ELSE NULL END,
    'expires_on',    CASE WHEN v_lost_at IS NULL THEN NULL
                          ELSE v_lost_at + public.streak_restore_window_days() END,
    'freeze_would_cover', v_freeze_ok
  );
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. restore_streak — prove the caller
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Body is 101's verbatim apart from the guard. This is the one that actually
-- spends something, so it is the one the hole mattered for.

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
  IF NOT public.streak_rpc_caller_allowed(p_user_id) THEN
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
    'needs_study_today', v_new_last < v_today
  );
END;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. Re-state the grants, now without anon
-- ═══════════════════════════════════════════════════════════════════════════
--
-- CREATE OR REPLACE preserves an existing ACL, so the revokes in section 2
-- still stand for the two functions above. Re-stating is belt and braces, and
-- documents the intended end state in one place.

REVOKE ALL ON FUNCTION public.streak_restore_status(UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.restore_streak(UUID, TEXT)        FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.streak_restore_status(UUID, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_streak(UUID, TEXT)        TO authenticated, service_role;
