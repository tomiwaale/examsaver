-- ============================================================
-- Migration 015: Allow authenticated users to insert their own profile
-- ============================================================
-- The profiles table had no INSERT policy, so the upsert in signUp
-- was silently blocked by RLS, leaving username null.
-- ============================================================

create policy "Users can insert own profile"
  on public.profiles
  for insert
  with check (auth.uid() = id);
