-- ============================================================
-- Migration 072: Carry phone + username through signup metadata.
--
-- Why: with "Confirm email" enabled, auth.signUp() returns NO
-- session — the user is not authenticated until they enter the
-- 6-digit code. The Flutter client used to write phone/username
-- with a post-signUp upsert against public.profiles, which RLS
-- rejects without a session ("Users can update own profile"
-- requires auth.uid() = id). Both values would be silently lost
-- on every signup.
--
-- Fix: the client now passes them in signUp(data: {...}), which
-- lands in auth.users.raw_user_meta_data, and handle_new_user
-- copies them onto the profile row it already creates. No
-- session needed — the trigger is SECURITY DEFINER.
--
-- Structure note: username is applied in a SEPARATE guarded
-- statement, never inline in the profile INSERT. profiles.username
-- carries a UNIQUE constraint plus a format CHECK (012), so a
-- collision or a malformed value would abort the INSERT — and
-- 054's outer handler would swallow it, leaving the user with NO
-- PROFILE ROW AT ALL. Losing a username is recoverable; losing
-- the profile is not. The client pre-checks availability before
-- signUp so this path is only reached on a genuine race.
--
-- 054's contract is preserved throughout: every side effect is
-- wrapped so it can never abort account creation.
-- ============================================================

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_username TEXT;
BEGIN
  -- ── Essential: the profile row itself. Only columns that cannot conflict. ──
  BEGIN
    INSERT INTO public.profiles (id, display_name, email, phone)
    VALUES (
      NEW.id,
      COALESCE(NEW.raw_user_meta_data->>'display_name', split_part(NEW.email, '@', 1)),
      NEW.email,
      NULLIF(NEW.raw_user_meta_data->>'phone', '')
    )
    ON CONFLICT (id) DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'handle_new_user profile insert failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  -- ── Optional: username. Isolated so a collision cannot cost the profile. ──
  BEGIN
    v_username := lower(NULLIF(trim(NEW.raw_user_meta_data->>'username'), ''));

    -- Mirror the 012 CHECK so a malformed value is skipped, not raised.
    IF v_username IS NOT NULL
       AND length(v_username) BETWEEN 3 AND 20
       AND v_username ~ '^[a-z0-9_]+$'
       AND NOT EXISTS (
         SELECT 1 FROM public.profiles p WHERE lower(p.username) = v_username
       )
    THEN
      UPDATE public.profiles
      SET username = v_username
      WHERE id = NEW.id AND username IS NULL;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- Lost race on the unique index, or anything else: the account still works,
    -- the user just picks a username later.
    RAISE WARNING 'handle_new_user username apply failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  RETURN NEW;
END;
$$;
