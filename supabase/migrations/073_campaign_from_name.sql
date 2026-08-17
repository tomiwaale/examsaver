-- ============================================================
-- Migration 073: Per-campaign sender display name.
--
-- Until now the inbox name for every campaign came from the
-- RESEND_FROM_EMAIL edge-function secret, so changing it meant a
-- CLI command and applied to welcome/follow-up mail at the same
-- time. Admins could not send one campaign as "Tomi from
-- ExamSaver" and the next as plain "ExamSaver".
--
-- from_name is nullable and NULL means "use RESEND_FROM_EMAIL as
-- configured" — the existing behaviour, so campaigns already in
-- the table are unaffected.
--
-- Only the display NAME is customisable. The address stays
-- whatever RESEND_FROM_EMAIL holds, because Resend rejects sends
-- from any domain it has not verified; letting an admin type a
-- full address would just produce failed sends.
-- ============================================================

ALTER TABLE public.email_campaigns
  ADD COLUMN IF NOT EXISTS from_name TEXT;

-- Keep it short enough to survive inbox truncation, and reject the CR/LF that
-- would allow SMTP header injection via the From line. The edge function
-- strips these too — belt and braces, since this column is also writable by
-- anything holding the service-role key.
ALTER TABLE public.email_campaigns
  DROP CONSTRAINT IF EXISTS email_campaigns_from_name_valid;

ALTER TABLE public.email_campaigns
  ADD CONSTRAINT email_campaigns_from_name_valid
  CHECK (
    from_name IS NULL
    OR (length(trim(from_name)) BETWEEN 1 AND 60
        AND from_name !~ '[\r\n]')
  );

COMMENT ON COLUMN public.email_campaigns.from_name IS
  'Inbox display name for this campaign. NULL = fall back to RESEND_FROM_EMAIL.';
