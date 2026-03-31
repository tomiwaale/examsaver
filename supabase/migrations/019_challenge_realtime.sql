-- ============================================================
-- Migration 019: Challenge Realtime Publication
-- ============================================================
-- Challenge listeners in the Flutter app depend on Postgres Changes.
-- Add the challenge tables to Supabase's realtime publication so
-- invite banners, pending-session updates, and answer sync can flow.

ALTER PUBLICATION supabase_realtime
  ADD TABLE public.challenge_sessions;

ALTER PUBLICATION supabase_realtime
  ADD TABLE public.challenge_answers;
