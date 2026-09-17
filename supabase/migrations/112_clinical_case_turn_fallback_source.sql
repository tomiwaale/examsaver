-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 112: `fallback` is a render source
-- ─────────────────────────────────────────────────────────────────────────────
--
-- The engine has always been able to produce four kinds of reply. patient.py
-- says so on the Reply dataclass:
--
--     source: str    # 'verbatim' | 'model' | 'template' | 'fallback'
--
-- The column in 108 only ever allowed three of them. So the one reply a student
-- is most likely to provoke — asking something the case does not cover, which
-- returns UNKNOWN_REPLY with source 'fallback' — could not be written down. The
-- insert violated the CHECK, the turn endpoint returned 500, and the student
-- got silence where the patient should have said "I don't know about that one,
-- doctor."
--
-- Worth being precise about how bad that was: every cue-matched question worked
-- perfectly, so the feature looked healthy in every demo. It broke only when a
-- student went off the blueprint, which is exactly the moment a real clerking
-- starts, and it broke in the way hardest to report — no reply, no error.
--
-- The fix is to let the column say what the engine can produce. 'fallback' is
-- NOT a synonym for 'template': a template reply is authored text standing in
-- for a model that failed, while a fallback means nothing in the case matched
-- at all. That distinction is the signal for which cues need widening, so
-- collapsing the two to keep the old constraint would throw away the only
-- evidence of a gap in a published case.
--
-- Depends on: 108 (clinical_case_turns).
-- ─────────────────────────────────────────────────────────────────────────────

ALTER TABLE public.clinical_case_turns
  DROP CONSTRAINT IF EXISTS clinical_case_turns_render_source_check;

ALTER TABLE public.clinical_case_turns
  ADD CONSTRAINT clinical_case_turns_render_source_check CHECK (
    render_source IS NULL
    OR render_source IN ('verbatim', 'model', 'template', 'fallback')
  );

COMMENT ON COLUMN public.clinical_case_turns.render_source IS
  'How the reply was produced: verbatim (authored text), model (rendered), template (authored stand-in for a failed model), fallback (nothing in the case matched).';
