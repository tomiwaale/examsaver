-- ============================================================
-- Migration 084: YouTube imports are a paid-plan feature
--
-- Transcribing a YouTube video costs a full Gemini media pass
-- per import — by far the most expensive way to create a
-- material — so questions and summaries from a YouTube link are
-- reserved for paid plans. Every other link kind added in
-- 079_material_url_sources.sql (webpage, Google Docs/Slides,
-- direct audio/video) stays available on Free.
-- ============================================================

ALTER TABLE public.subscription_plans
  ADD COLUMN IF NOT EXISTS can_youtube_import BOOLEAN NOT NULL DEFAULT FALSE;

UPDATE public.subscription_plans SET can_youtube_import = FALSE WHERE id = 'free';
UPDATE public.subscription_plans SET can_youtube_import = TRUE  WHERE id = 'standard';
UPDATE public.subscription_plans SET can_youtube_import = TRUE  WHERE id = 'premium';
