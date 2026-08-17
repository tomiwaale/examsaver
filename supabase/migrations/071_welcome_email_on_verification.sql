-- ============================================================
-- Migration 071: Fire the welcome email on email VERIFICATION,
-- not on profile creation.
--
-- Problem: on_profile_created_welcome (053, hardened in 054,
-- re-pointed at call_edge_function in 068) is an AFTER INSERT
-- trigger on public.profiles. The profile row is written by
-- handle_new_user the instant auth.users gets a row — i.e. the
-- moment someone submits the signup form, before they have
-- proved they own the address. Consequences:
--   * once "Confirm email" is enabled, every unverified and
--     every mistyped/fake address receives a welcome email;
--   * those land in spam traps and bounce, which degrades the
--     Resend sending reputation for the whole domain.
--
-- Fix: move the trigger to auth.users and key it off
-- email_confirmed_at.
--
--   INSERT with email_confirmed_at already set
--       -> send immediately. This is the CURRENT behaviour of
--          the project (Confirm email is still OFF, so Supabase
--          stamps email_confirmed_at at creation) and also
--          covers admin-created / invited / OAuth users. So
--          this migration is a no-op for today's signup flow
--          and starts gating the moment confirmations go on.
--
--   UPDATE where email_confirmed_at goes NULL -> NOT NULL
--       -> send at the moment the user enters their code.
--
-- The trigger is scoped to `UPDATE OF email_confirmed_at` and
-- additionally requires the NULL -> NOT NULL transition, so the
-- many other writes Supabase Auth makes to auth.users
-- (last_sign_in_at, refresh tokens, password changes, ...)
-- never re-fire it.
--
-- Existing users are unaffected: their email_confirmed_at is
-- already non-NULL, so no UPDATE transition ever occurs. Belt
-- and braces, email_lifecycle_sends UNIQUE (user_id, step) plus
-- the `already_sent` check in handleWelcome() make a duplicate
-- welcome impossible even if this trigger double-fired.
--
-- 054's rule still applies and is preserved: this runs inside
-- the signup / confirm transaction, so it must never raise.
-- ============================================================

-- ── 1. Retire the profiles-insert trigger ────────────────────────────────────

DROP TRIGGER IF EXISTS on_profile_created_welcome ON public.profiles;
DROP FUNCTION IF EXISTS public.send_welcome_email_on_signup();

-- ── 2. Verification-gated welcome ────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.send_welcome_email_on_verified()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Only the "email just became confirmed" edge counts.
  IF TG_OP = 'INSERT' THEN
    IF NEW.email_confirmed_at IS NULL THEN
      RETURN NEW;
    END IF;
  ELSE
    IF NEW.email_confirmed_at IS NULL OR OLD.email_confirmed_at IS NOT NULL THEN
      RETURN NEW;
    END IF;
  END IF;

  -- Phone-only accounts have no address to welcome; marketing_contacts skips
  -- them too (054 §2), so the edge function would only answer 'no_contact'.
  IF NEW.email IS NULL OR NEW.email = '' THEN
    RETURN NEW;
  END IF;

  BEGIN
    PERFORM public.call_edge_function(
      'send-lifecycle-email',
      jsonb_build_object('user_id', NEW.id)
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'send_welcome_email_on_verified failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.send_welcome_email_on_verified() FROM PUBLIC, anon, authenticated;

-- Name sorts after on_auth_user_created ('c' < 'e'), so handle_new_user has
-- already written public.profiles when this fires on the INSERT path —
-- email_lifecycle_sends.user_id references profiles(id).
DROP TRIGGER IF EXISTS on_auth_user_email_confirmed ON auth.users;

CREATE TRIGGER on_auth_user_email_confirmed
  AFTER INSERT OR UPDATE OF email_confirmed_at ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.send_welcome_email_on_verified();
