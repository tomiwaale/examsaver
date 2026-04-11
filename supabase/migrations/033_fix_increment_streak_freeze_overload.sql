-- Drop both overloads of increment_streak_freeze to resolve PGRST203 ambiguity
DROP FUNCTION IF EXISTS public.increment_streak_freeze(uuid, date);
DROP FUNCTION IF EXISTS public.increment_streak_freeze(uuid, text);

-- Recreate with a single TEXT signature (Flutter sends month as 'YYYY-MM-DD' string)
CREATE FUNCTION public.increment_streak_freeze(p_user_id UUID, p_month TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today DATE := CURRENT_DATE;
  v_month DATE := p_month::DATE;
BEGIN
  -- Mark the profile as frozen for today
  UPDATE public.profiles
     SET streak_frozen_until = v_today
   WHERE id = p_user_id;

  -- Track monthly freeze usage
  INSERT INTO public.usage_tracking (user_id, month, streak_freezes_used)
  VALUES (p_user_id, v_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    streak_freezes_used = public.usage_tracking.streak_freezes_used + 1,
    updated_at          = NOW();
END;
$$;
