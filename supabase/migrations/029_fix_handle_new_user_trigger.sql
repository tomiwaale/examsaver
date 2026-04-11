-- ============================================================
-- Migration 029: Fix handle_new_user trigger
--
-- "Database error saving new user" (500) is caused by a trigger
-- on auth.users that fails when inserting into profiles.
-- This migration replaces it with a version that matches the
-- current profiles schema (all NOT NULL columns supplied, newer
-- columns have defaults so they are not listed explicitly).
-- ============================================================

-- 1. Replace the trigger function with a safe version
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, display_name, email)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'display_name', split_part(NEW.email, '@', 1)),
    NEW.email
  )
  ON CONFLICT (id) DO NOTHING;   -- Flutter upsert after signup handles the rest
  RETURN NEW;
END;
$$;

-- 2. Re-create the trigger (drop first in case it already exists)
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;

CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();
