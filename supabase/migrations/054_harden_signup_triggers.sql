-- ============================================================
-- Migration 054: Harden signup-path triggers
--
-- Symptom: new signups fail with a 500
--   {"code":"unexpected_failure","message":"Database error saving new user"}
--
-- Root cause: two AFTER INSERT triggers on public.profiles run
-- *inside the signup transaction*:
--   * on_profile_email_sync      (052) — marketing_contacts sync
--   * on_profile_created_welcome (053) — welcome email via pg_net/vault
-- Neither had an exception handler, so ANY error they raise
-- (a missing vault secret, a NULL http url, a pg_net hiccup, a
-- constraint edge case) aborts the whole INSERT, which Supabase
-- Auth reports as "Database error saving new user".
--
-- These side effects are non-essential: marketing sync and the
-- welcome email must never be able to block account creation.
-- This migration re-defines the three signup-path functions so
-- their side-effect bodies run inside a BEGIN ... EXCEPTION block
-- that logs a WARNING (visible in Postgres logs) and continues.
-- ============================================================

-- ── 1. handle_new_user (029) — profile row is essential, but guard anyway ─────
--    If the profile INSERT itself fails we still swallow it so auth.users
--    creation succeeds; the Flutter client upserts the profile right after
--    signUp, so the row is recreated on the very next call.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  BEGIN
    INSERT INTO public.profiles (id, display_name, email)
    VALUES (
      NEW.id,
      COALESCE(NEW.raw_user_meta_data->>'display_name', split_part(NEW.email, '@', 1)),
      NEW.email
    )
    ON CONFLICT (id) DO NOTHING;   -- Flutter upsert after signup handles the rest
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'handle_new_user failed for %: % (%)', NEW.id, SQLERRM, SQLSTATE;
  END;
  RETURN NEW;
END;
$$;

-- ── 2. sync_marketing_contact_from_profile (052) — non-essential ──────────────
CREATE OR REPLACE FUNCTION public.sync_marketing_contact_from_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  BEGIN
    IF TG_OP = 'UPDATE' AND NEW.email IS DISTINCT FROM OLD.email THEN
      UPDATE public.marketing_contacts
      SET user_id = NULL, updated_at = now()
      WHERE user_id = NEW.id;
    END IF;

    -- Skip rows with no usable email (e.g. phone-only signups) rather than
    -- tripping the marketing_contacts.email NOT NULL constraint.
    IF NEW.email IS NOT NULL AND NEW.email <> '' THEN
      INSERT INTO public.marketing_contacts (email, source, user_id)
      VALUES (NEW.email, 'app_user', NEW.id)
      ON CONFLICT (lower(email)) DO UPDATE
        SET user_id = EXCLUDED.user_id,
            source = 'app_user',
            updated_at = now()
        WHERE public.marketing_contacts.user_id IS NULL
           OR public.marketing_contacts.user_id = EXCLUDED.user_id;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'sync_marketing_contact_from_profile failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;
  RETURN NEW;
END;
$$;

-- ── 3. send_welcome_email_on_signup (053) — non-essential ─────────────────────
CREATE OR REPLACE FUNCTION public.send_welcome_email_on_signup()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_url         TEXT;
  v_anon_key    TEXT;
  v_cron_secret TEXT;
BEGIN
  BEGIN
    SELECT value INTO v_url         FROM vault.secrets WHERE name = 'supabase_url';
    SELECT value INTO v_anon_key    FROM vault.secrets WHERE name = 'supabase_anon_key';
    SELECT value INTO v_cron_secret FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET';

    -- Without a base URL there is nowhere to send; skip quietly.
    IF v_url IS NULL OR v_url = '' THEN
      RAISE WARNING 'send_welcome_email_on_signup: supabase_url vault secret missing, skipping welcome for %', NEW.id;
      RETURN NEW;
    END IF;

    PERFORM net.http_post(
      url     => v_url || '/functions/v1/send-lifecycle-email',
      headers => jsonb_build_object(
        'Content-Type',  'application/json',
        'Authorization', 'Bearer ' || COALESCE(v_anon_key, ''),
        'x-cron-secret', COALESCE(v_cron_secret, '')
      ),
      body    => jsonb_build_object('user_id', NEW.id)
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'send_welcome_email_on_signup failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;
  RETURN NEW;
END;
$$;
