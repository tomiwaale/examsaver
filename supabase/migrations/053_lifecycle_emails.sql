-- ============================================================
-- Migration 053: Lifecycle emails (welcome + onboarding follow-ups)
--
-- 1. email_lifecycle_sends — idempotency log; one row per
--    (user_id, step). Service-role only, like the other
--    marketing tables (052).
--
-- 2. on_profile_created_welcome — AFTER INSERT trigger on
--    profiles that fires send-lifecycle-email with the new
--    user's id, so a welcome email goes out within seconds of
--    signup. Async (pg_net), so it never blocks signup.
--
-- 3. send-lifecycle-followups cron — daily sweep that sends the
--    day-3 (followup_1) and day-7 (followup_2) emails. Timing is
--    anchored to the WELCOME send inside the edge function, so
--    existing users (no welcome record) are never back-filled.
--
-- Requires: pg_cron + pg_net (enabled in 031/047).
-- ============================================================

-- ── 1. Idempotency log ───────────────────────────────────────────────────────

CREATE TABLE public.email_lifecycle_sends (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  contact_id UUID REFERENCES public.marketing_contacts(id) ON DELETE SET NULL,
  step       TEXT NOT NULL CHECK (step IN ('welcome', 'followup_1', 'followup_2')),
  status     TEXT NOT NULL DEFAULT 'sent' CHECK (status IN ('sent', 'failed')),
  error      TEXT,
  sent_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, step)
);

CREATE INDEX idx_email_lifecycle_sends_step ON public.email_lifecycle_sends (step, status);

ALTER TABLE public.email_lifecycle_sends ENABLE ROW LEVEL SECURITY;
-- No policies: service-role only, same as marketing_contacts / email_campaigns.

-- ── 2. Welcome trigger (immediate, via pg_net) ───────────────────────────────
-- Mirrors notify_challenge_outcome (032): SECURITY DEFINER, x-cron-secret auth.

CREATE OR REPLACE FUNCTION public.send_welcome_email_on_signup()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM net.http_post(
    url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url')
                 || '/functions/v1/send-lifecycle-email',
    headers => jsonb_build_object(
      'Content-Type',  'application/json',
      'Authorization', 'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
      'x-cron-secret', (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
    ),
    body    => jsonb_build_object('user_id', NEW.id)
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_profile_created_welcome ON public.profiles;

CREATE TRIGGER on_profile_created_welcome
  AFTER INSERT ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.send_welcome_email_on_signup();

-- ── 3. Follow-up sweep cron — daily 09:30 UTC (10:30 WAT) ────────────────────

SELECT cron.unschedule('send-lifecycle-followups')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'send-lifecycle-followups'
);

SELECT cron.schedule(
  'send-lifecycle-followups',
  '30 9 * * *',
  $$
    SELECT net.http_post(
      url     => (SELECT value FROM vault.secrets WHERE name = 'supabase_url') || '/functions/v1/send-lifecycle-email',
      headers => jsonb_build_object(
        'Content-Type',  'application/json',
        'Authorization', 'Bearer ' || (SELECT value FROM vault.secrets WHERE name = 'supabase_anon_key'),
        'x-cron-secret', (SELECT value FROM vault.secrets WHERE name = 'REENGAGEMENT_CRON_SECRET')
      ),
      body    => '{"mode":"sweep"}'::jsonb
    );
  $$
);
