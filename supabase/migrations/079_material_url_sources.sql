-- ============================================================
-- Migration 079: URL-sourced materials
--
-- Lets a material come from a link (YouTube, webpage, Google
-- Doc/Slides, or a direct audio/video URL) instead of an
-- uploaded file. Extends the source enum from 075_topic_quizzes.sql
-- and records the original link for display purposes.
-- ============================================================

ALTER TABLE public.materials
  DROP CONSTRAINT IF EXISTS materials_source_check;

ALTER TABLE public.materials
  ADD CONSTRAINT materials_source_check
  CHECK (source IN ('upload', 'topic', 'url'));

ALTER TABLE public.materials
  ADD COLUMN IF NOT EXISTS source_url TEXT;
