-- Let a challenger delete their own challenge that never got off the ground.
--
-- challenge_sessions had SELECT/INSERT/UPDATE policies but no DELETE one, so
-- the client's rollback after a failed question generation
-- (createSession's catch block) silently matched zero rows and returned no
-- error. The result was a zombie invite: pending, no questions, sitting in the
-- opponent's inbox while the challenger saw only an error. Accepting one
-- stranded both players on a screen with no questions to show.
--
-- Scoped to 'pending' so a challenger can never delete a match an opponent has
-- already accepted or played — cancelling one of those is an UPDATE to
-- 'expired', which the existing participant policy already covers.
-- challenge_questions and challenge_answers cascade from the session row.
CREATE POLICY "Challenger can delete a pending session"
  ON public.challenge_sessions FOR DELETE
  USING (auth.uid() = challenger_id AND status = 'pending');
