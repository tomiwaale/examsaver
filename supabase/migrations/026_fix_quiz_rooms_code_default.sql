-- ============================================================
-- Migration 026: Fix quiz_rooms code & share_token defaults
--
-- quiz_rooms was created before generate_room_code() existed,
-- so the code and share_token columns have no DEFAULT set.
-- This migration patches the existing table in place.
-- ============================================================

-- 1. Ensure the room-code generator function exists
CREATE OR REPLACE FUNCTION public.generate_room_code()
RETURNS TEXT LANGUAGE plpgsql AS $$
DECLARE
  chars TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  code  TEXT := 'QUIZ-';
  i     INT;
BEGIN
  FOR i IN 1..4 LOOP
    code := code || substr(chars, floor(random() * length(chars) + 1)::int, 1);
  END LOOP;
  RETURN code;
END;
$$;

-- 2. Add code column if somehow missing, then set/fix its default
ALTER TABLE public.quiz_rooms
  ADD COLUMN IF NOT EXISTS code TEXT;

ALTER TABLE public.quiz_rooms
  ALTER COLUMN code SET DEFAULT public.generate_room_code();

-- Backfill any NULL codes (rows created before this migration)
UPDATE public.quiz_rooms
  SET code = public.generate_room_code()
  WHERE code IS NULL;

-- Enforce NOT NULL + UNIQUE
ALTER TABLE public.quiz_rooms
  ALTER COLUMN code SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS quiz_rooms_code_key ON public.quiz_rooms(code);

-- 3. Add share_token column if somehow missing, then set/fix its default
ALTER TABLE public.quiz_rooms
  ADD COLUMN IF NOT EXISTS share_token TEXT;

ALTER TABLE public.quiz_rooms
  ALTER COLUMN share_token SET DEFAULT gen_random_uuid()::TEXT;

-- Backfill any NULL share_tokens
UPDATE public.quiz_rooms
  SET share_token = gen_random_uuid()::TEXT
  WHERE share_token IS NULL;

ALTER TABLE public.quiz_rooms
  ALTER COLUMN share_token SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS quiz_rooms_share_token_key ON public.quiz_rooms(share_token);
