-- ============================================================
-- Migration 068: Repair ALL database → edge-function calls.
--
-- Root cause (diagnosed 2026-08-04 via 067): every pg_net call
-- site read secrets with `SELECT value FROM vault.secrets`, but
--   1. vault.secrets has no `value` column (columns: id, name,
--      description, secret, key_id, nonce, ...), so the query
--      throws `column "value" does not exist`; and
--   2. Vault was EMPTY anyway — no supabase_url /
--      supabase_anon_key secrets were ever created.
--
-- Blast radius: the welcome-email trigger (053/054) silently
-- skipped every signup; the seven notification/email cron jobs
-- (031, 047, 048, 053, 061) failed on every run (confirmed in
-- cron.job_run_details); the challenge-outcome trigger (032/034)
-- threw inside challenge status updates with no exception guard.
--
-- Fix:
--   1. Populate Vault (supabase_url + supabase_anon_key — both
--      public client-side values, stored here so cron/trigger SQL
--      has one canonical source).
--   2. One hardened helper, public.call_edge_function(), that
--      reads vault.decrypted_secrets (the documented interface),
--      never throws, and is the single call site to fix next time.
--   3. Re-point both trigger functions and all seven cron jobs at
--      the helper.
--   4. public.admin_pipeline_diag() (service-role only) to
--      observe vault/cron/pg_net health without SQL access.
--   5. Drop the temporary 067 diagnostic table.
-- ============================================================

-- ── 0. Cleanup of 067 ────────────────────────────────────────────────────────

DROP TABLE IF EXISTS public._email_diag;

-- ── 1. Vault secrets ─────────────────────────────────────────────────────────
-- Idempotent: replace by name. Values are the same ones shipped in the
-- Flutter/admin clients (anon key is public by design).

DO $$
BEGIN
  DELETE FROM vault.secrets WHERE name IN ('supabase_url', 'supabase_anon_key');
  PERFORM vault.create_secret(
    'https://creddpmsvklrcpoyflqy.supabase.co',
    'supabase_url'
  );
  PERFORM vault.create_secret(
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImNyZWRkcG1zdmtscmNwb3lmbHF5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzQ0NTA5NjksImV4cCI6MjA5MDAyNjk2OX0.YLagHwrJ1gvwlABOJ1UfuhStyXUeyzGbjioekvga6Rw',
    'supabase_anon_key'
  );
END $$;

-- ── 2. The one true call site ────────────────────────────────────────────────
-- Never throws: a broken Vault or pg_net must degrade to a WARNING, never to
-- an aborted signup/challenge write or a failed cron run that masks the cause.

CREATE OR REPLACE FUNCTION public.call_edge_function(
  p_function TEXT,
  p_body     JSONB DEFAULT '{}'::jsonb
)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_url        TEXT;
  v_anon       TEXT;
  v_secret     TEXT;
  v_request_id BIGINT;
BEGIN
  SELECT decrypted_secret INTO v_url    FROM vault.decrypted_secrets WHERE name = 'supabase_url';
  SELECT decrypted_secret INTO v_anon   FROM vault.decrypted_secrets WHERE name = 'supabase_anon_key';
  SELECT decrypted_secret INTO v_secret FROM vault.decrypted_secrets WHERE name = 'REENGAGEMENT_CRON_SECRET';

  IF v_url IS NULL OR v_url = '' THEN
    RAISE WARNING 'call_edge_function(%): supabase_url missing from Vault, skipping', p_function;
    RETURN NULL;
  END IF;

  SELECT net.http_post(
    url     => v_url || '/functions/v1/' || p_function,
    headers => jsonb_build_object(
      'Content-Type',  'application/json',
      'Authorization', 'Bearer ' || COALESCE(v_anon, ''),
      'x-cron-secret', COALESCE(v_secret, '')
    ),
    body    => COALESCE(p_body, '{}'::jsonb),
    timeout_milliseconds => 15000
  ) INTO v_request_id;

  RETURN v_request_id;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'call_edge_function(%) failed: % [%]', p_function, SQLERRM, SQLSTATE;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.call_edge_function(TEXT, JSONB) FROM PUBLIC, anon, authenticated;

-- ── 3a. Welcome-email trigger (keeps 054's never-block-signup guarantee) ─────

CREATE OR REPLACE FUNCTION public.send_welcome_email_on_signup()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  BEGIN
    PERFORM public.call_edge_function(
      'send-lifecycle-email',
      jsonb_build_object('user_id', NEW.id)
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'send_welcome_email_on_signup failed for %: % (%)',
      NEW.id, SQLERRM, SQLSTATE;
  END;
  RETURN NEW;
END;
$$;

-- ── 3b. Challenge-outcome trigger (034 semantics + exception guard) ──────────
-- The 032/034 version had NO guard, so its vault error aborted the underlying
-- challenge_sessions status update itself.

CREATE OR REPLACE FUNCTION public.notify_challenge_outcome()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF OLD.status = 'pending' AND NEW.status IN ('active', 'expired', 'declined') THEN
    BEGIN
      PERFORM public.call_edge_function(
        'notify-challenge-outcome',
        jsonb_build_object('session_id', NEW.id)
      );
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'notify_challenge_outcome failed for %: % (%)',
        NEW.id, SQLERRM, SQLSTATE;
    END;
  END IF;
  RETURN NEW;
END;
$$;

-- ── 4. Reschedule every edge-function cron on the helper ─────────────────────

DO $$
DECLARE
  spec RECORD;
BEGIN
  FOR spec IN
    SELECT * FROM (VALUES
      ('send-morning-greeting',           '0 8 * * *',   'send-morning-greeting',           '{}'::jsonb),
      ('send-streak-reminders',           '0 18 * * *',  'send-streak-reminders',           '{}'::jsonb),
      ('send-weekly-digest',              '0 10 * * 0',  'send-weekly-digest',              '{}'::jsonb),
      ('send-due-review-reminders',       '0 13 * * *',  'send-due-review-reminders',       '{}'::jsonb),
      ('send-lifecycle-followups',        '30 9 * * *',  'send-lifecycle-email',            '{"mode":"sweep"}'::jsonb),
      ('retry-challenge-notifications',   '*/5 * * * *', 'retry-challenge-notifications',   '{}'::jsonb),
      ('send-reengagement-notifications', '0 16 * * *',  'send-reengagement-notifications', '{}'::jsonb)
    ) AS t(jobname, schedule, edge_function, body)
  LOOP
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = spec.jobname) THEN
      PERFORM cron.unschedule(spec.jobname);
    END IF;
    PERFORM cron.schedule(
      spec.jobname,
      spec.schedule,
      format(
        'SELECT public.call_edge_function(%L, %L::jsonb);',
        spec.edge_function,
        spec.body::text
      )
    );
  END LOOP;
END $$;

-- ── 5. Observability without SQL access (service-role only) ──────────────────

CREATE OR REPLACE FUNCTION public.admin_pipeline_diag()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  result JSONB;
BEGIN
  SELECT jsonb_build_object(
    'vault_secrets', (SELECT jsonb_agg(name ORDER BY name) FROM vault.secrets),
    'pg_net_version', (SELECT extversion FROM pg_extension WHERE extname = 'pg_net'),
    'cron_jobs', (
      SELECT jsonb_agg(jsonb_build_object(
               'name', jobname, 'schedule', schedule,
               'active', active, 'command', LEFT(command, 120)
             ) ORDER BY jobname)
      FROM cron.job
    ),
    'recent_cron_runs', (
      SELECT jsonb_agg(x)
      FROM (
        SELECT j.jobname, d.status, LEFT(COALESCE(d.return_message, ''), 160) AS message,
               d.start_time
        FROM cron.job_run_details d
        JOIN cron.job j USING (jobid)
        ORDER BY d.start_time DESC
        LIMIT 20
      ) x
    ),
    'recent_http_responses', (
      SELECT jsonb_agg(x)
      FROM (
        SELECT id, status_code, LEFT(COALESCE(error_msg, ''), 120) AS error, created
        FROM net._http_response
        ORDER BY id DESC
        LIMIT 20
      ) x
    )
  ) INTO result;
  RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_pipeline_diag() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_pipeline_diag() TO service_role;
