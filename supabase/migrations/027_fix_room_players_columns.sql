-- ============================================================
-- Migration 027: Fix quiz_room_players missing columns
--
-- Migration 024 patched most columns but missed display_name,
-- which is required by the backend when adding a player.
-- ============================================================

-- display_name is NOT NULL in the full schema; add with a
-- temporary default so existing rows don't violate the constraint.
ALTER TABLE public.quiz_room_players
  ADD COLUMN IF NOT EXISTS display_name TEXT NOT NULL DEFAULT '';

-- Drop the stopgap default so future inserts must supply it explicitly.
ALTER TABLE public.quiz_room_players
  ALTER COLUMN display_name DROP DEFAULT;
