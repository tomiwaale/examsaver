-- ============================================================
-- Migration 024: Quiz Room Schema Sync
-- Repairs older quiz-room tables that were created before the
-- current room/material challenge flow existed.
-- ============================================================

ALTER TABLE IF EXISTS public.quiz_rooms
  ADD COLUMN IF NOT EXISTS material_id UUID REFERENCES public.materials(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS material_title TEXT,
  ADD COLUMN IF NOT EXISTS max_players INTEGER NOT NULL DEFAULT 20;

ALTER TABLE IF EXISTS public.quiz_room_players
  ADD COLUMN IF NOT EXISTS guest_name TEXT,
  ADD COLUMN IF NOT EXISTS guest_token TEXT UNIQUE DEFAULT gen_random_uuid()::TEXT,
  ADD COLUMN IF NOT EXISTS avatar_url TEXT,
  ADD COLUMN IF NOT EXISTS score INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS rank INTEGER,
  ADD COLUMN IF NOT EXISTS finished BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE IF EXISTS public.quiz_room_answers
  ADD COLUMN IF NOT EXISTS points INTEGER NOT NULL DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_quiz_rooms_material_id
  ON public.quiz_rooms(material_id);

CREATE INDEX IF NOT EXISTS idx_quiz_room_players_guest_token
  ON public.quiz_room_players(guest_token);
