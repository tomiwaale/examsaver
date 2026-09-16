-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 111: Live transcript
-- ─────────────────────────────────────────────────────────────────────────────
--
-- In a voice session the app is not the one writing turns — the LiveKit worker
-- is, from its own process. So the phone has no local copy of what was just
-- said and nothing to render.
--
-- The obvious answer is LiveKit's own transcription events. This uses Postgres
-- Changes instead, for one reason: `clinical_case_turns` is already the
-- transcript the mark is computed from. Rendering anything else means two
-- sources that can disagree, and the one on screen would be the one NOT being
-- marked. Subscribing to the real thing removes the question.
--
-- Safe to publish: the table's RLS already restricts SELECT to the session's
-- owner, and Supabase applies RLS to realtime, so a student receives only their
-- own turns.
--
-- Depends on: 108 (clinical_case_turns and its RLS).
-- ─────────────────────────────────────────────────────────────────────────────

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.clinical_case_turns;
EXCEPTION
  WHEN duplicate_object THEN
    RAISE NOTICE 'clinical_case_turns is already in supabase_realtime';
END;
$$;

-- Postgres Changes sends only the primary key on UPDATE/DELETE unless the
-- table replicates its full row. The app needs the whole turn (content, role,
-- render_source) on INSERT, which FULL guarantees regardless of how the
-- publication was configured.
ALTER TABLE public.clinical_case_turns REPLICA IDENTITY FULL;
