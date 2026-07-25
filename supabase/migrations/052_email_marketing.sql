-- ============================================================
-- Migration 052: Email marketing
--
-- Adds a unified send-target table (marketing_contacts) covering
-- both existing app users (synced automatically from profiles)
-- and imported external contacts who have no ExamSaver account
-- (e.g. a pasted list from another platform), plus an
-- email_campaigns table recording each admin "send now" action.
--
-- Mirrors the push-notification system's shape: service-role-only
-- tables (no RLS policies, like device_tokens), aggregate send
-- counts rather than per-recipient logs.
-- ============================================================

CREATE TABLE public.marketing_contacts (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email           TEXT NOT NULL,
  source          TEXT NOT NULL CHECK (source IN ('app_user', 'import')),
  user_id         UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  import_batch    TEXT,
  tags            TEXT[] NOT NULL DEFAULT '{}',
  unsubscribed_at TIMESTAMPTZ,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX idx_marketing_contacts_email_lower ON public.marketing_contacts (lower(email));
CREATE INDEX idx_marketing_contacts_user_id ON public.marketing_contacts (user_id);
CREATE INDEX idx_marketing_contacts_source_batch ON public.marketing_contacts (source, import_batch);

ALTER TABLE public.marketing_contacts ENABLE ROW LEVEL SECURITY;
-- No policies: only the service-role key (edge functions, admin API routes) touches this table.

CREATE TABLE public.email_campaigns (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  subject        TEXT NOT NULL,
  html_body      TEXT NOT NULL,
  segment_filter JSONB NOT NULL DEFAULT '{}',
  status         TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'sending', 'sent', 'failed')),
  created_by     UUID REFERENCES public.profiles(id),
  target_count   INTEGER NOT NULL DEFAULT 0,
  sent_count     INTEGER NOT NULL DEFAULT 0,
  failed_count   INTEGER NOT NULL DEFAULT 0,
  error          TEXT,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  sent_at        TIMESTAMPTZ
);

ALTER TABLE public.email_campaigns ENABLE ROW LEVEL SECURITY;
-- No policies: service-role only, same as marketing_contacts.

-- Keep marketing_contacts in sync with profiles.email, mirroring the
-- handle_new_user trigger style (029_fix_handle_new_user_trigger.sql).
CREATE OR REPLACE FUNCTION public.sync_marketing_contact_from_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.email IS DISTINCT FROM OLD.email THEN
    -- Detach the contact row that pointed at this user under their old email;
    -- a fresh row (or an existing import row) is attached below under the new email.
    UPDATE public.marketing_contacts
    SET user_id = NULL, updated_at = now()
    WHERE user_id = NEW.id;
  END IF;

  INSERT INTO public.marketing_contacts (email, source, user_id)
  VALUES (NEW.email, 'app_user', NEW.id)
  ON CONFLICT (lower(email)) DO UPDATE
    SET user_id = EXCLUDED.user_id,
        source = 'app_user',
        updated_at = now()
    WHERE public.marketing_contacts.user_id IS NULL
       OR public.marketing_contacts.user_id = EXCLUDED.user_id;
  -- unsubscribed_at is intentionally never touched here — opt-out is sticky
  -- even when a contact's source/user_id changes (e.g. an imported medquiz
  -- contact who later signs up for ExamSaver keeps their unsubscribe status).

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_profile_email_sync ON public.profiles;

CREATE TRIGGER on_profile_email_sync
  AFTER INSERT OR UPDATE OF email ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_marketing_contact_from_profile();

-- Backfill existing profiles once.
INSERT INTO public.marketing_contacts (email, source, user_id)
SELECT email, 'app_user', id FROM public.profiles
ON CONFLICT (lower(email)) DO NOTHING;
