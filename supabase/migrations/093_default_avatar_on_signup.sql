-- ============================================================
-- Migration 093: Give every new account a generated avatar.
--
-- Before this, a user with no uploaded photo rendered as a
-- coloured circle with one letter in it — so a leaderboard, a
-- room lobby or a followers list was a column of identical grey
-- discs. handle_new_user (072) leaves profiles.avatar_url NULL,
-- and most users never open Edit Profile.
--
-- This fires generate-avatar the moment the profile row lands.
-- That function mints a DiceBear PNG, stores it in our own
-- `avatars` bucket (035) and writes the Supabase URL back — so
-- avatar_url always points at storage we control, never at
-- api.dicebear.com. Nothing at read time gains a dependency.
--
-- 054's contract holds: the call is wrapped so a broken Vault,
-- a dead pg_net or a DiceBear outage can never abort a signup.
-- A user who slips through simply keeps the letter fallback and
-- can pick a look in Edit Profile.
--
-- The trigger is on public.profiles, not auth.users, because the
-- edge function reads the profile row before writing to it —
-- firing off auth.users would race handle_new_user's INSERT.
-- ============================================================

CREATE OR REPLACE FUNCTION public.assign_default_avatar()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Only ever fills a gap. Belt-and-braces with the same check inside the
  -- edge function: an avatar someone chose is never overwritten.
  IF NEW.avatar_url IS NOT NULL THEN
    RETURN NEW;
  END IF;

  BEGIN
    PERFORM public.call_edge_function(
      'generate-avatar',
      jsonb_build_object('user_id', NEW.id)
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'assign_default_avatar failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.assign_default_avatar() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_profile_created_assign_avatar ON public.profiles;

CREATE TRIGGER on_profile_created_assign_avatar
  AFTER INSERT ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.assign_default_avatar();

-- ── Backfill for existing users ──────────────────────────────────────────────
--
-- NOT run automatically. Every row here is one DiceBear request, and their
-- raster endpoint is rate-limited to ~10/s, so a single sweep over the whole
-- table would be throttled and half the calls would fail silently.
--
-- Run it by hand in batches, waiting for one to finish before the next:
--
--   DO $backfill$
--   DECLARE r RECORD;
--   BEGIN
--     FOR r IN
--       SELECT id FROM public.profiles WHERE avatar_url IS NULL LIMIT 200
--     LOOP
--       PERFORM public.call_edge_function(
--         'generate-avatar', jsonb_build_object('user_id', r.id));
--       PERFORM pg_sleep(0.2);   -- stay under DiceBear's raster rate limit
--     END LOOP;
--   END
--   $backfill$;
--
-- Progress:  SELECT count(*) FROM public.profiles WHERE avatar_url IS NULL;
