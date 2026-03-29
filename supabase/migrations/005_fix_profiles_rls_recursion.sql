-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 005 — Fix infinite recursion in profiles RLS policies
--
-- Root cause: "Admins can read all profiles" and "Admins can update any profile"
-- both query the profiles table from within a policy ON the profiles table.
-- Supabase re-evaluates RLS for the inner SELECT, causing infinite recursion.
--
-- Fix: introduce a SECURITY DEFINER function that reads the role column while
-- bypassing RLS, then reference it in the policies.
-- ─────────────────────────────────────────────────────────────────────────────

-- 1. Helper: returns true if the calling user has role = 'admin'
--    SECURITY DEFINER means it runs as the function owner (postgres), not the
--    calling user, so RLS is NOT evaluated for the inner profiles lookup.
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid()
      AND role = 'admin'
  );
$$;

-- 2. Drop the recursive policies added in migration 002
DROP POLICY IF EXISTS "Admins can read all profiles"  ON public.profiles;
DROP POLICY IF EXISTS "Admins can update any profile" ON public.profiles;

-- 3. Recreate them using the non-recursive helper
CREATE POLICY "Admins can read all profiles"
  ON public.profiles FOR SELECT
  USING (auth.uid() = id OR public.is_admin());

CREATE POLICY "Admins can update any profile"
  ON public.profiles FOR UPDATE
  USING (auth.uid() = id OR public.is_admin());
