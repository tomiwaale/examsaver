-- ============================================================
-- Migration 063: Fix phone-based contact matching
-- ============================================================
-- profiles.phone is stored in E.164 format (e.g. '+2348012345678'), but the
-- Flutter client normalises device-contact numbers by stripping all
-- non-digit characters *including* the '+', then does an exact match against
-- p.phone in find_users_by_phones(). The two sides can never agree, so
-- phone-based friend discovery has never actually matched anyone.
--
-- Fix: match on the last 10 digits of the phone number (the national
-- significant number, ignoring leading trunk/country-code digits) instead of
-- the full string. This is a pragmatic heuristic — not full E.164
-- normalisation via a library — but it resolves the mismatch for the common
-- case without adding a phone-parsing dependency.
-- ============================================================

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS phone_last10 TEXT
  GENERATED ALWAYS AS (right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 10)) STORED;

CREATE INDEX IF NOT EXISTS idx_profiles_phone_last10
  ON public.profiles (phone_last10)
  WHERE length(phone_last10) = 10;

CREATE OR REPLACE FUNCTION find_users_by_phones(phone_numbers text[])
RETURNS TABLE (
  id           uuid,
  display_name text,
  streak       integer,
  xp           integer
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    p.id,
    p.display_name,
    p.streak,
    p.xp
  FROM public.profiles p
  WHERE length(p.phone_last10) = 10
    AND p.phone_last10 = any(phone_numbers)
    AND p.id != auth.uid()
    AND NOT EXISTS (
      SELECT 1 FROM public.follows f
      WHERE f.follower_id = auth.uid()
        AND f.following_id = p.id
    );
$$;
