-- Add source reference to challenge and quiz room questions.
-- This stores a short verbatim quote from the source document that
-- supports the correct answer, giving users confidence the content
-- is grounded in their uploaded materials.

ALTER TABLE public.challenge_questions
  ADD COLUMN IF NOT EXISTS reference TEXT;

ALTER TABLE public.quiz_room_questions
  ADD COLUMN IF NOT EXISTS reference TEXT;
