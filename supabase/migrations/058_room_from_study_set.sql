-- ============================================================================
-- Migration 058: Challenge friends on an exact saved quiz
--
-- When a user shares a quiz as a challenge, the room previously knew only the
-- material — so the backend drew from the question bank or re-generated with
-- Gemini, and the friends never saw the actual questions being "shared".
--
-- quiz_rooms.study_set_id pins a room to one saved quiz: the room serves that
-- set's items verbatim, with no bank draw and no model call.
-- ============================================================================

ALTER TABLE public.quiz_rooms
  ADD COLUMN IF NOT EXISTS study_set_id UUID
    REFERENCES public.study_sets(id) ON DELETE SET NULL;

-- ON DELETE SET NULL: archiving hides a quiz but deleting its row must not
-- take down historical rooms — the room's questions live on in
-- quiz_room_questions regardless.

COMMENT ON COLUMN public.quiz_rooms.study_set_id IS
  'When set, the room serves this saved quiz''s questions verbatim instead of drawing from the bank or generating.';
