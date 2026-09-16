-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 109: The viva plan
-- ─────────────────────────────────────────────────────────────────────────────
--
-- After the student presents, the consultant's questions are chosen ONCE and
-- stored on the session.
--
-- Why stored rather than recomputed per question: selection is deterministic
-- and reads the coverage map, so recomputing it on every turn would let a match
-- landing mid-viva change which questions remain. Two runs of the same clerking
-- would stop being comparable, and worse, a student could probe for their own
-- gaps by answering badly and watching the questions shift.
--
-- Both columns are server-owned and added to the guard in 108. Without that a
-- student can UPDATE their own session row and set viva_index past the end,
-- skipping every question they did not like while still being marked as having
-- completed the viva.
--
-- The expected answers are deliberately NOT stored here. The plan is a row the
-- student can read; a model answer is exactly what they must not see before
-- they give theirs, so it is looked up from the pinned revision at the moment
-- the judge or the consultant needs it.
--
-- Depends on: 108 (clinical_case_sessions and its column guard).
-- ─────────────────────────────────────────────────────────────────────────────

ALTER TABLE public.clinical_case_sessions
  ADD COLUMN IF NOT EXISTS viva_plan JSONB NOT NULL DEFAULT '[]'::jsonb;

ALTER TABLE public.clinical_case_sessions
  ADD COLUMN IF NOT EXISTS viva_index INTEGER NOT NULL DEFAULT 0
    CHECK (viva_index >= 0);


-- ═══════════════════════════════════════════════════════════════════════════
-- THE GUARD, EXTENDED
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Replaced wholesale rather than patched, so the full list of server-owned
-- columns stays readable in one place. Same fail-closed shape as 108: service
-- contexts short-circuit, everyone else has every column below pinned back.

CREATE OR REPLACE FUNCTION public.clinical_case_sessions_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.is_service_context() THEN
    NEW.updated_at := NOW();
    RETURN NEW;
  END IF;

  NEW.user_id           := OLD.user_id;
  NEW.case_id           := OLD.case_id;
  NEW.revision_id       := OLD.revision_id;
  NEW.client_session_id := OLD.client_session_id;
  NEW.phase             := OLD.phase;
  NEW.status            := OLD.status;
  NEW.matched_rubric    := OLD.matched_rubric;
  NEW.penalties         := OLD.penalties;
  NEW.submissions       := OLD.submissions;
  NEW.judge_verdicts    := OLD.judge_verdicts;
  NEW.score             := OLD.score;
  NEW.percent           := OLD.percent;
  NEW.outcome           := OLD.outcome;
  NEW.scoring_version   := OLD.scoring_version;
  NEW.turn_count        := OLD.turn_count;
  NEW.llm_call_count    := OLD.llm_call_count;
  NEW.audio_seconds     := OLD.audio_seconds;
  NEW.leak_rejections   := OLD.leak_rejections;
  -- New in 109. viva_index especially: a student who can advance it can skip
  -- every question they do not fancy and still finish the viva.
  NEW.viva_plan         := OLD.viva_plan;
  NEW.viva_index        := OLD.viva_index;
  NEW.started_at        := OLD.started_at;
  NEW.last_turn_at      := OLD.last_turn_at;
  NEW.completed_at      := OLD.completed_at;
  NEW.created_at        := OLD.created_at;
  NEW.updated_at        := NOW();

  RETURN NEW;
END;
$$;
