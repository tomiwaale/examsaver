-- ============================================================
-- Migration 025: Award XP RPC
-- Provides a single, security-definer function that any
-- authenticated caller (backend service role or Flutter RPC)
-- can use to increment a user's XP.
--
-- XP rules:
--   Flashcard review   → +1 XP per card  (called from backend)
--   MCQ session done   → +5 XP per session (called from Flutter)
--   Fill-blank done    → +5 XP per session (called from Flutter)
-- ============================================================

CREATE OR REPLACE FUNCTION public.award_xp(p_user_id UUID, p_amount INTEGER)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  UPDATE public.profiles
  SET xp = xp + p_amount
  WHERE id = p_user_id;
$$;
