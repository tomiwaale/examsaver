-- ============================================================
-- Migration 100: One idempotent call for finishing a session
-- ============================================================
-- Finishing a quiz credits three things: the streak, some XP, and a line in
-- the activity feed. The session screens did that as three separate RPCs, and
-- because they ran before the results were recorded, the first one to fail took
-- the rest of the completion down with it — including the results themselves.
-- Offline that failure is guaranteed, which made a finished offline quiz vanish.
--
-- Folding the three into one function fixes that ordering hazard at the source
-- and buys two more things:
--
--   * **Idempotent replay.** award_xp and log_activity are additive, so a
--     completion replayed from a device's offline queue would award the XP and
--     append the feed line twice. This claims the client's mutation id first
--     (migration 099) and returns false if it has already been applied.
--     update_streak was always idempotent per day; the other two were not.
--
--   * **One round trip instead of three**, for online sessions too.
--
-- The caller is taken from auth.uid() rather than a parameter: this is SECURITY
-- DEFINER, and a user_id argument would let any authenticated caller award XP
-- to somebody else.
-- ============================================================

CREATE OR REPLACE FUNCTION public.apply_session_completion(
  p_local_date          TEXT,
  p_xp                  INTEGER,
  p_activity_type       TEXT,
  p_activity_metadata   JSONB DEFAULT '{}',
  -- Null for a live call that is not replayable; the offline queue always
  -- supplies one.
  p_client_mutation_id  TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF p_client_mutation_id IS NOT NULL THEN
    BEGIN
      INSERT INTO public.sync_mutations (user_id, client_mutation_id, kind)
      VALUES (v_user_id, p_client_mutation_id, 'session_completion');
    EXCEPTION WHEN unique_violation THEN
      -- Already applied. Reported rather than raised: the caller's queue should
      -- treat this as a success and drop the entry, not retry it.
      RETURN FALSE;
    END;
  END IF;

  -- p_local_date is the device's calendar day, which is what keeps a session
  -- studied offline on Friday from landing as Sunday's streak when it syncs.
  -- update_streak clamps anything more than a day off the server's date.
  PERFORM public.update_streak(v_user_id, p_local_date);

  IF COALESCE(p_xp, 0) > 0 THEN
    PERFORM public.award_xp(v_user_id, p_xp);
  END IF;

  PERFORM public.log_activity(v_user_id, p_activity_type, COALESCE(p_activity_metadata, '{}'::JSONB));

  RETURN TRUE;
END;
$$;

REVOKE ALL ON FUNCTION public.apply_session_completion(TEXT, INTEGER, TEXT, JSONB, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.apply_session_completion(TEXT, INTEGER, TEXT, JSONB, TEXT) TO authenticated;

COMMENT ON FUNCTION public.apply_session_completion(TEXT, INTEGER, TEXT, JSONB, TEXT) IS
  'Credits streak, XP and the activity feed for one finished session. Returns false when the mutation id has already been applied.';
