-- ============================================================================
-- Migration 077: get_random_practice_question — home-screen widget content
--
-- Returns ONE MCQ question for the current user's home-screen widget:
-- prefers a due question_mastery row (SM-2 scheduling added in 049), falling
-- back to a random question from any saved MCQ study_set if nothing is due
-- yet (new users, or everything already reviewed today). Deliberately omits
-- correct_index — this payload lands in a home-screen widget that can be
-- screenshotted or glanced at by anyone near the device, so the answer must
-- never ship to it.
--
-- Follows the same auth.uid()-wins-over-p_user_id ownership pattern as
-- get_saved_quizzes (057): an authenticated end user always gets their own
-- data regardless of what they pass as p_user_id; p_user_id is only honoured
-- when auth.uid() is null, i.e. service-role calls from the backend.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_random_practice_question(p_user_id UUID)
RETURNS TABLE (
  study_set_id   UUID,
  material_id    UUID,
  material_title TEXT,
  question_index INT,
  question       TEXT,
  options        JSONB,   -- JSON array of option strings; NO correct_index
  source         TEXT     -- 'due' | 'random'
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := COALESCE(auth.uid(), p_user_id);
  v_set_id UUID;
  v_idx    INT;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  -- 1) Due branch: any question_mastery row for an mcq set that is due
  --    (never scheduled, or past its SM-2 next_review_at), uniformly random
  --    among due candidates. Guard against a stale question_index in case
  --    the set's items array ever shrank after mastery rows were written.
  SELECT qm.study_set_id, qm.question_index
    INTO v_set_id, v_idx
    FROM public.question_mastery qm
    JOIN public.study_sets ss ON ss.id = qm.study_set_id
   WHERE qm.user_id = v_caller
     AND ss.type = 'mcq'
     AND ss.is_archived = FALSE
     AND qm.question_index < ss.question_count
     AND (qm.next_review_at IS NULL OR qm.next_review_at <= now())
   ORDER BY random()
   LIMIT 1;

  IF v_set_id IS NOT NULL THEN
    RETURN QUERY
      SELECT ss.id, ss.material_id, m.title,
             v_idx,
             (ss.items -> v_idx ->> 'question')::TEXT,
             (ss.items -> v_idx -> 'options'),
             'due'::TEXT
        FROM public.study_sets ss
        JOIN public.materials m ON m.id = ss.material_id
       WHERE ss.id = v_set_id;
    RETURN;
  END IF;

  -- 2) Fallback: no due questions yet — pick a random saved mcq set, then a
  --    random index inside it.
  SELECT ss.id INTO v_set_id
    FROM public.study_sets ss
    JOIN public.materials m ON m.id = ss.material_id
   WHERE m.user_id = v_caller
     AND ss.type = 'mcq'
     AND ss.is_archived = FALSE
     AND ss.question_count > 0
   ORDER BY random()
   LIMIT 1;

  IF v_set_id IS NULL THEN
    RETURN; -- zero rows: widget shows an empty "generate your first quiz" state
  END IF;

  SELECT floor(random() * ss.question_count)::INT INTO v_idx
    FROM public.study_sets ss WHERE ss.id = v_set_id;

  RETURN QUERY
    SELECT ss.id, ss.material_id, m.title,
           v_idx,
           (ss.items -> v_idx ->> 'question')::TEXT,
           (ss.items -> v_idx -> 'options'),
           'random'::TEXT
      FROM public.study_sets ss
      JOIN public.materials m ON m.id = ss.material_id
     WHERE ss.id = v_set_id;
END;
$$;

REVOKE ALL ON FUNCTION public.get_random_practice_question(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_random_practice_question(UUID)
  TO authenticated, service_role;
