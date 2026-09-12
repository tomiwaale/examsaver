-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 096 — App release gate
--
-- The server-side half of "please update the app". Play's own in-app update
-- flow (in_app_update, wired up in core/services/app_update_service.dart)
-- handles the ordinary nudge on Android and needs nothing here. This table is
-- for the case Play cannot help with: a build that is already on phones and is
-- actively broken against the current backend, where the only fix is to stop
-- it running until it updates.
--
-- Five decisions worth recording:
--
--   1. The rule lives in a row, not in a shipped constant. The whole point is
--      to change the verdict AFTER the bad build has left the building — a
--      constant compiled into 1.3.0 is useless for stopping 1.3.0. Nothing in
--      the app decides whether the app is too old; it only asks.
--
--   2. The read path is an RPC granted to anon, not SELECT on the table.
--      A forced-update check has to work before login, because the breakage
--      being escaped may well be at login. Granting anon SELECT on a config
--      table to get that would also hand every scraper the table; the RPC
--      returns a verdict about one build and nothing else.
--
--   3. The status vocabulary ('ok' | 'optional' | 'required') is a
--      forward-compatibility contract with builds that already shipped. An old
--      client only understands the statuses it was compiled with, so a new one
--      added here would reach it as gibberish. The client treats anything it
--      does not recognise as 'ok' (app_update_service.dart) — which means a
--      future status can only ever fail open, never brick an old build. Add
--      statuses in that knowledge, and never repurpose an existing one.
--
--   4. min_supported_build <= latest_build is a CHECK, not a convention. A
--      floor above the newest published build forces every user to an update
--      that does not exist: the app blocks, the store has nothing newer, and
--      there is no way out from the user's side. It is the one mistake this
--      feature can make that users cannot escape, so the database refuses it.
--
--   5. The seeded floor is 0 — the gate ships inert and blocks nobody. Turning
--      it on is a deliberate UPDATE by a human who has decided an outage is
--      the lesser harm, never a side effect of running migrations.
--
-- Web is deliberately absent: a web client loads the newest build on refresh,
-- so it has no version to be stale at. The RPC answers 'ok' for any platform
-- with no row, so an unseeded platform is never gated.
--
-- Depends on: 001 (profiles), 005 (public.is_admin).
-- ─────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. Table
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.app_releases (
  -- One row per store-distributed platform. No 'web' row by design (see above).
  platform            TEXT PRIMARY KEY
                        CHECK (platform IN ('android', 'ios')),

  -- The newest build in the store, as the integer after the + in pubspec.yaml's
  -- `version:` (1.3.0+10 → 10). This is Android's versionCode and iOS's
  -- CFBundleVersion; it is what the client reports and the only thing compared.
  latest_build        INT NOT NULL CHECK (latest_build > 0),

  -- Display only ("1.3.0"). Shown in the prompt because "update to 1.4.0" reads
  -- like something a person chose and "update to build 11" does not.
  latest_version      TEXT NOT NULL,

  -- The floor. Anything below this is refused service until it updates.
  -- 0 means "block nobody", which is where it starts and where it should
  -- spend nearly all of its life.
  min_supported_build INT NOT NULL DEFAULT 0 CHECK (min_supported_build >= 0),

  -- Shown to the user in both the optional and the forced prompt. Keep it
  -- about what they get or what is broken, not about build numbers.
  update_message      TEXT,

  -- Overrides the store URL the app falls back to. Useful if the listing ever
  -- moves; normally NULL.
  store_url           TEXT,

  updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_by          UUID REFERENCES public.profiles(id) ON DELETE SET NULL,

  -- The un-escapable mistake. See decision 4 in the header.
  CONSTRAINT app_releases_floor_not_above_latest
    CHECK (min_supported_build <= latest_build)
);

COMMENT ON TABLE public.app_releases IS
  'Per-platform update gate. Raise min_supported_build only to stop a build '
  'that is actively broken; it locks those users out until they update.';

-- ═══════════════════════════════════════════════════════════════════════════
-- 2. updated_at
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.touch_app_releases_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS app_releases_touch_updated_at ON public.app_releases;
CREATE TRIGGER app_releases_touch_updated_at
  BEFORE UPDATE ON public.app_releases
  FOR EACH ROW EXECUTE FUNCTION public.touch_app_releases_updated_at();

-- ═══════════════════════════════════════════════════════════════════════════
-- 3. RLS
-- ═══════════════════════════════════════════════════════════════════════════
--
-- No SELECT policy for ordinary users: clients read this through
-- app_release_status() below, which is SECURITY DEFINER and bypasses RLS.

ALTER TABLE public.app_releases ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins can read app releases" ON public.app_releases;
CREATE POLICY "Admins can read app releases"
  ON public.app_releases FOR SELECT
  USING (public.is_admin());

DROP POLICY IF EXISTS "Admins can write app releases" ON public.app_releases;
CREATE POLICY "Admins can write app releases"
  ON public.app_releases FOR ALL
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- ═══════════════════════════════════════════════════════════════════════════
-- 4. app_release_status — the only read path
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Answers one question: this platform, this build — is it fine, stale, or
-- refused? Every ambiguity resolves to 'ok', because the failure mode of a
-- false 'required' (a user locked out of a working app) is far worse than the
-- failure mode of a false 'ok' (a user keeps running a slightly old build).

CREATE OR REPLACE FUNCTION public.app_release_status(
  p_platform TEXT,
  p_build    INT
)
RETURNS TABLE (
  status         TEXT,
  latest_build   INT,
  latest_version TEXT,
  update_message TEXT,
  store_url      TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.app_releases%ROWTYPE;
BEGIN
  -- A client that cannot read its own build number reports NULL. It gets 'ok':
  -- we will not lock someone out on the strength of a number we never saw.
  IF p_build IS NULL OR p_build <= 0 OR p_platform IS NULL THEN
    RETURN QUERY SELECT 'ok'::TEXT, NULL::INT, NULL::TEXT, NULL::TEXT, NULL::TEXT;
    RETURN;
  END IF;

  SELECT * INTO v_row
  FROM public.app_releases r
  WHERE r.platform = lower(btrim(p_platform));

  -- Unseeded platform (web, or iOS before it ships) — nothing to enforce.
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'ok'::TEXT, NULL::INT, NULL::TEXT, NULL::TEXT, NULL::TEXT;
    RETURN;
  END IF;

  RETURN QUERY
  SELECT
    CASE
      WHEN p_build < v_row.min_supported_build THEN 'required'
      WHEN p_build < v_row.latest_build        THEN 'optional'
      ELSE 'ok'
    END::TEXT,
    v_row.latest_build,
    v_row.latest_version,
    v_row.update_message,
    v_row.store_url;
END;
$$;

REVOKE ALL ON FUNCTION public.app_release_status(TEXT, INT) FROM PUBLIC;
-- anon included: the forced-update check runs before login. See decision 2.
GRANT EXECUTE ON FUNCTION public.app_release_status(TEXT, INT)
  TO anon, authenticated, service_role;

-- ═══════════════════════════════════════════════════════════════════════════
-- 5. Seed
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Matches pubspec.yaml at the time of writing (1.3.0+10) with the floor at 0,
-- so every existing install reads 'ok'. Bump latest_build/latest_version on
-- each release; leave min_supported_build alone unless a build is broken.

INSERT INTO public.app_releases (platform, latest_build, latest_version, min_supported_build)
VALUES ('android', 10, '1.3.0', 0)
ON CONFLICT (platform) DO NOTHING;

-- ═══════════════════════════════════════════════════════════════════════════
-- 6. Runbook
-- ═══════════════════════════════════════════════════════════════════════════
--
-- There is deliberately no admin-dashboard control for this. Raising the floor
-- logs every user of a build out of the app until they update; that is a
-- break-glass action and it should cost a deliberate trip to SQL, not a stray
-- click. These are the only two statements anyone should need.
--
-- On every release — routine, safe, affects nobody's access:
--
--   UPDATE public.app_releases
--      SET latest_build   = 11,
--          latest_version = '1.4.0',
--          update_message = 'Faster practice sessions and a fix for …'
--    WHERE platform = 'android';
--
-- To stop a broken build — only when the app is genuinely unusable, and only
-- after the replacement is LIVE in the store, not merely in review. There is
-- no way back for a user who is blocked with nothing to update to:
--
--   UPDATE public.app_releases
--      SET min_supported_build = 11,   -- must be <= latest_build; the CHECK
--                                      -- will reject anything else
--          update_message = 'This version can no longer sync your materials.'
--    WHERE platform = 'android';
--
-- To lift it again, set min_supported_build back to 0. Clients pick the change
-- up on their next cold start or foreground resume — there is no push, so
-- allow a few minutes before expecting the block to clear everywhere.
