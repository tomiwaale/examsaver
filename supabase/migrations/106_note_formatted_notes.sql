-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 106: Formatted notes on a recording
-- ─────────────────────────────────────────────────────────────────────────────
--
-- A transcript is a record of what was said. It is not something anyone
-- revises from: an hour of speech is a wall of text with the drug dose buried
-- three paragraphs into a digression about parking.
--
-- So a recording now carries two texts, and they answer different questions:
--
--   transcript  — what was actually said, verbatim, speaker-separated. The
--                 durable asset. If the model mangles a rewrite, this is what
--                 makes that recoverable.
--   notes_md    — the same content organised into headings and bullets, which
--                 is what the student opens by default and edits.
--
-- Deliberately NOT the existing `summaries` table. A summary compresses and is
-- allowed to drop the exception the consultant mentioned once; these notes must
-- keep every clinical fact and merely arrange them. Different job, different
-- prompt, different column — and a note that has been converted to a material
-- can still have its own summary generated alongside.
--
-- notes_md is populated after the note is already `ready`, not before. The
-- transcript is useful on its own, so a formatting failure must degrade to
-- "no notes yet" rather than holding back the thing that already worked.
--
-- Depends on: 105.
-- ─────────────────────────────────────────────────────────────────────────────

ALTER TABLE public.notes
  ADD COLUMN IF NOT EXISTS notes_md TEXT,
  -- Set the first time the student changes the notes themselves, the same way
  -- transcript_edited tracks the transcript. It is also the guard on
  -- regeneration: rewriting from the transcript would throw away their edits,
  -- so the app asks first when this is true.
  ADD COLUMN IF NOT EXISTS notes_edited BOOLEAN NOT NULL DEFAULT FALSE,
  -- 'pending' from the moment a transcript lands until the rewrite finishes,
  -- so the Notes tab can say "writing up" instead of looking empty and broken.
  ADD COLUMN IF NOT EXISTS notes_status TEXT NOT NULL DEFAULT 'pending'
    CHECK (notes_status IN ('pending', 'ready', 'error'));

-- Finds notes whose rewrite never finished — a redeploy mid-generation, or a
-- model outage. Partial, because the overwhelming majority are 'ready'.
CREATE INDEX IF NOT EXISTS idx_notes_awaiting_format
  ON public.notes (created_at)
  WHERE notes_status = 'pending';


-- ═══════════════════════════════════════════════════════════════════════════
-- The column guard has to learn about the new columns
-- ═══════════════════════════════════════════════════════════════════════════
--
-- 105's trigger pins every column it does not explicitly allow, so without this
-- a student editing their notes would silently have the edit reverted — the
-- write would succeed and change nothing, which is the worst way to lose work.
--
-- notes_md and notes_edited are theirs to change. notes_status is not: it
-- describes a server-side job.

CREATE OR REPLACE FUNCTION public.notes_guard_server_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- The backend writes as service_role and owns every column. COALESCE so a
  -- NULL role falls through to the restrictive branch rather than short-
  -- circuiting the whole IF — same fail-closed shape as 103.
  IF COALESCE(auth.role() = 'service_role', FALSE) THEN
    NEW.updated_at := NOW();
    RETURN NEW;
  END IF;

  NEW.user_id             := OLD.user_id;
  NEW.status              := OLD.status;
  NEW.material_id         := OLD.material_id;
  NEW.declared_seconds    := OLD.declared_seconds;
  NEW.duration_seconds    := OLD.duration_seconds;
  NEW.total_parts         := OLD.total_parts;
  NEW.parts_received      := OLD.parts_received;
  NEW.provider            := OLD.provider;
  NEW.provider_model      := OLD.provider_model;
  NEW.provider_request_id := OLD.provider_request_id;
  NEW.client_note_id      := OLD.client_note_id;
  NEW.created_at          := OLD.created_at;
  NEW.notes_status        := OLD.notes_status;
  NEW.updated_at          := NOW();

  IF NEW.transcript IS DISTINCT FROM OLD.transcript THEN
    NEW.transcript_edited := TRUE;
  END IF;

  IF NEW.notes_md IS DISTINCT FROM OLD.notes_md THEN
    NEW.notes_edited := TRUE;
  END IF;

  RETURN NEW;
END;
$$;

-- Existing rows predate the rewrite step and have no notes to wait for.
-- Leaving them 'pending' would show every old note a spinner that never ends.
UPDATE public.notes
   SET notes_status = 'ready'
 WHERE notes_md IS NULL
   AND status IN ('ready', 'error');
