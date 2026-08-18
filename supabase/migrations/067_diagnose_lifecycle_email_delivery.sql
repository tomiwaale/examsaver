-- ============================================================
-- Migration 067: TEMPORARY diagnostic for the dead lifecycle-email
-- pipeline (welcome trigger + follow-up cron have produced zero
-- sends since 2026-07-26 despite 20 signups).
--
-- Captures, into public._email_diag, the state the trigger depends
-- on: vault secret readability (both access patterns), recent
-- pg_net responses, cron run history, and the triggers present on
-- profiles. Read via REST with the service role, then dropped by
-- the follow-up fix migration.
-- ============================================================

CREATE TABLE IF NOT EXISTS public._email_diag (
  k          TEXT PRIMARY KEY,
  v          TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public._email_diag ENABLE ROW LEVEL SECURITY;
-- No policies: service-role only.

CREATE OR REPLACE FUNCTION pg_temp.diag_put(p_k TEXT, p_v TEXT)
RETURNS VOID LANGUAGE sql AS $$
  INSERT INTO public._email_diag (k, v) VALUES (p_k, LEFT(COALESCE(p_v, '<null>'), 3000))
  ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v, created_at = now();
$$;

DO $$
DECLARE
  v_txt TEXT;
BEGIN
  -- 1. Which secrets exist in Vault?
  BEGIN
    SELECT string_agg(name, ', ' ORDER BY name) INTO v_txt FROM vault.secrets;
    PERFORM pg_temp.diag_put('vault_secret_names', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('vault_secret_names_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;

  -- 2. The exact read pattern the trigger uses (053/054): vault.secrets.value
  BEGIN
    SELECT value INTO v_txt FROM vault.secrets WHERE name = 'supabase_url';
    PERFORM pg_temp.diag_put('trigger_pattern_supabase_url', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('trigger_pattern_supabase_url_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;

  -- 3. The documented Vault read pattern: vault.decrypted_secrets.decrypted_secret
  BEGIN
    SELECT decrypted_secret INTO v_txt FROM vault.decrypted_secrets WHERE name = 'supabase_url';
    PERFORM pg_temp.diag_put('decrypted_pattern_supabase_url', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('decrypted_pattern_supabase_url_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;

  -- 4. Columns vault.secrets actually has
  BEGIN
    SELECT string_agg(column_name, ', ' ORDER BY ordinal_position) INTO v_txt
    FROM information_schema.columns
    WHERE table_schema = 'vault' AND table_name = 'secrets';
    PERFORM pg_temp.diag_put('vault_secrets_columns', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('vault_secrets_columns_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;

  -- 5. Recent pg_net responses (did any trigger/cron request go out, and how did it end?)
  BEGIN
    SELECT string_agg(
             r.id::TEXT || ' ' || COALESCE(r.status_code::TEXT, 'no-status')
               || ' ' || COALESCE(LEFT(r.error_msg, 90), '')
               || ' @' || r.created::TEXT,
             E'\n' ORDER BY r.id DESC)
    INTO v_txt
    FROM (SELECT id, status_code, error_msg, created
          FROM net._http_response ORDER BY id DESC LIMIT 15) r;
    PERFORM pg_temp.diag_put('net_recent_responses', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('net_recent_responses_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;

  -- 6. Is anything sitting unsent in the pg_net queue?
  BEGIN
    SELECT count(*)::TEXT INTO v_txt FROM net.http_request_queue;
    PERFORM pg_temp.diag_put('net_queue_depth', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('net_queue_depth_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;

  -- 7. Follow-up cron: does the job exist and how have recent runs ended?
  BEGIN
    SELECT string_agg(
             x.start_time::TEXT || ' ' || x.status || ' ' || COALESCE(LEFT(x.return_message, 120), ''),
             E'\n' ORDER BY x.start_time DESC)
    INTO v_txt
    FROM (SELECT d.start_time, d.status, d.return_message
          FROM cron.job_run_details d
          JOIN cron.job j USING (jobid)
          WHERE j.jobname = 'send-lifecycle-followups'
          ORDER BY d.start_time DESC LIMIT 7) x;
    PERFORM pg_temp.diag_put('cron_lifecycle_runs', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('cron_lifecycle_runs_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;

  -- 8. Triggers currently on profiles (is on_profile_created_welcome present/enabled?)
  BEGIN
    SELECT string_agg(tgname || '=' || tgenabled, ', ' ORDER BY tgname) INTO v_txt
    FROM pg_trigger
    WHERE tgrelid = 'public.profiles'::regclass AND NOT tgisinternal;
    PERFORM pg_temp.diag_put('profiles_triggers', v_txt);
  EXCEPTION WHEN OTHERS THEN
    PERFORM pg_temp.diag_put('profiles_triggers_ERR', SQLERRM || ' [' || SQLSTATE || ']');
  END;
END $$;
