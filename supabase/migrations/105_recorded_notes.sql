-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 105: Recorded notes
-- ─────────────────────────────────────────────────────────────────────────────
--
-- A student in a lecture or on a teaching ward round has no good way to
-- capture what is being said: writing it down means missing the next thing.
-- This adds recording + transcription as a first-class thing the app holds.
--
-- The occasion varies — a lecture, a ward round, a tutorial, a revision group
-- talking through a case — so nothing here is named for one of them. What they
-- share is the shape: speech the student wants as text they can study from.
--
-- Why a new table rather than another `materials.source` variant:
--
--   * Nothing durable is stored. The audio goes to the transcription provider
--     and is deleted the moment the transcript comes back — it is never written
--     to Supabase Storage. `materials` assumes a file_path that outlives
--     processing; a note has none from the start, not merely after cleanup.
--   * It is metered in minutes, not uploads. A 3-hour recording and a 30-second
--     one cost wildly different amounts and neither maps onto uploads_used.
--   * It is edited before it is worth anything. Audio recorded across a
--     lecture theatre or a ward mishears drug names, and a transcript the
--     student has corrected produces far better questions than one they have
--     not. `materials.raw_text` is machine-owned and nothing in the app
--     invites editing it.
--
-- So a note lives here, and only becomes a material when the student says it is
-- ready — at which point it joins the existing chunk/embed/generate pipeline
-- unchanged and every study tool works on it for free.
--
-- Depends on: 001 (materials, profiles), 007 (subscription_plans,
-- usage_tracking), 046 (subjects), 079 (materials.source CHECK).
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. THE NOTES TABLE
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.notes (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id             UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,

  title               TEXT NOT NULL DEFAULT 'Recording',

  -- No 'queued': that state exists only on the device, in the file outbox, for
  -- a recording the server has never heard of. By the time a row exists here
  -- the upload has at least started.
  status              TEXT NOT NULL DEFAULT 'uploading'
                        CHECK (status IN ('uploading', 'transcribing', 'ready', 'error')),

  transcript          TEXT,
  -- Set by the trigger below the first time the student changes the text.
  -- Worth measuring: an edited transcript is the leading indicator of whether
  -- the generated questions are any good.
  transcript_edited   BOOLEAN NOT NULL DEFAULT FALSE,

  -- What the device claimed when it asked permission to upload, and what the
  -- provider actually billed. Both are kept: the quota has to be checked before
  -- anything is spent (so declared), but the ledger has to settle against what
  -- was really charged (so duration). The gap between them is also the only
  -- way to notice a client under-declaring to dodge the cap.
  declared_seconds    INTEGER NOT NULL DEFAULT 0,
  duration_seconds    INTEGER NOT NULL DEFAULT 0,

  recorded_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  subject_id          UUID REFERENCES public.subjects(id) ON DELETE SET NULL,

  -- Set once the student turns this into study material. NULL until then, and
  -- it doubles as the idempotency key for the conversion endpoint.
  material_id         UUID REFERENCES public.materials(id) ON DELETE SET NULL,

  speaker_count       INTEGER,
  language            TEXT NOT NULL DEFAULT 'en',
  provider            TEXT NOT NULL DEFAULT 'deepgram',
  provider_model      TEXT,
  provider_request_id TEXT,

  -- Generated on the device when recording starts, and reused by every retry of
  -- the upload. On hospital wifi a response is lost often enough that this is
  -- not a nicety: see the unique constraint below.
  client_note_id      TEXT NOT NULL,

  -- How many parts the client said it would send, and how many have landed.
  -- A 3-hour recording is ~43 MB, well past what one request survives through
  -- Railway's proxy, so uploads arrive in pieces and resume from here.
  total_parts         INTEGER NOT NULL DEFAULT 1,
  parts_received      INTEGER NOT NULL DEFAULT 0,

  error_message       TEXT,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  -- The whole anti-double-charge mechanism. A retried upload collides here and
  -- the route hands back the row it already made, instead of transcribing and
  -- billing the same audio twice.
  UNIQUE (user_id, client_note_id)
);

CREATE INDEX IF NOT EXISTS idx_notes_user_created
  ON public.notes (user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notes_material
  ON public.notes (material_id) WHERE material_id IS NOT NULL;

-- Supports the stuck-note sweeper: FastAPI BackgroundTasks die with the
-- process, so a Railway redeploy mid-transcription would otherwise leave a note
-- spinning forever with its minutes already charged.
CREATE INDEX IF NOT EXISTS idx_notes_unfinished
  ON public.notes (created_at)
  WHERE status IN ('uploading', 'transcribing');


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. ROW LEVEL SECURITY
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.notes ENABLE ROW LEVEL SECURITY;

CREATE POLICY "notes_select_own" ON public.notes
  FOR SELECT USING (auth.uid() = user_id);

-- The student edits the transcript and the title straight from the app, the
-- same way material status is read straight from PostgREST. WHICH columns they
-- may touch is enforced by the trigger below, not here — RLS has no column
-- granularity.
CREATE POLICY "notes_update_own" ON public.notes
  FOR UPDATE USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "notes_delete_own" ON public.notes
  FOR DELETE USING (auth.uid() = user_id);

-- Deliberately no INSERT policy. Only the API creates notes, with the service
-- role: a client that could insert could mint a row without ever passing the
-- minutes check.


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. WHICH COLUMNS A CLIENT MAY CHANGE
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Same reasoning as 104: a permissive policy that happens to be safe today is
-- not a guarantee. Billing columns, provider bookkeeping and the material link
-- are server-owned — a user who could set material_id could point their note at
-- somebody else's material and read it through the join.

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
  NEW.updated_at          := NOW();

  IF NEW.transcript IS DISTINCT FROM OLD.transcript THEN
    NEW.transcript_edited := TRUE;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notes_guard ON public.notes;
CREATE TRIGGER trg_notes_guard
  BEFORE UPDATE ON public.notes
  FOR EACH ROW EXECUTE FUNCTION public.notes_guard_server_columns();


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. PLAN LIMIT: RECORDED MINUTES PER MONTH
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Transcription is billed by the minute and the plans are not, so this column
-- is the circuit breaker rather than the marketing. At list price a student
-- recording 20 h/month costs most of what Standard earns, before generation,
-- embeddings and the payment processor's cut. -1 = unlimited, as everywhere
-- else in this table; none of the three tiers uses it.

ALTER TABLE public.subscription_plans
  ADD COLUMN IF NOT EXISTS note_minutes_per_month INTEGER NOT NULL DEFAULT 30;

-- 30 min on Free is roughly one lecture — enough to feel the whole thing work
-- end to end, not enough to run a term on.
UPDATE public.subscription_plans SET note_minutes_per_month =   30 WHERE id = 'free';
UPDATE public.subscription_plans SET note_minutes_per_month =  600 WHERE id = 'standard';
UPDATE public.subscription_plans SET note_minutes_per_month = 1800 WHERE id = 'premium';


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. USAGE: SECONDS, NOT MINUTES
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Stored in seconds so a 40-second note does not cost a whole minute, and so
-- the declared-vs-actual reconciliation has somewhere to land without rounding
-- drift accumulating in somebody's favour.

ALTER TABLE public.usage_tracking
  ADD COLUMN IF NOT EXISTS note_seconds_used INTEGER NOT NULL DEFAULT 0;

-- Mirrors increment_upload_count (007) and increment_topic_quiz_count (075),
-- but takes a SIGNED delta: reconciliation refunds by passing a negative value
-- when the real duration came in under what the device declared, and a failed
-- transcription refunds the lot. Clamped at zero so a double refund cannot
-- hand somebody a negative balance to spend.
CREATE OR REPLACE FUNCTION public.add_note_seconds(
  p_user_id UUID,
  p_seconds INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_month DATE := DATE_TRUNC('month', NOW())::DATE;
  v_new   INTEGER;
BEGIN
  INSERT INTO public.usage_tracking (user_id, month, note_seconds_used)
  VALUES (p_user_id, v_month, GREATEST(0, p_seconds))
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    note_seconds_used = GREATEST(0, public.usage_tracking.note_seconds_used + p_seconds),
    updated_at        = NOW()
  RETURNING note_seconds_used INTO v_new;

  RETURN v_new;
END;
$$;

-- Only the backend adjusts the ledger. Same lockdown as 103/104: Postgres
-- grants EXECUTE to PUBLIC by default, and Supabase adds anon and authenticated
-- on top, which between them would let anyone refund their own usage.
REVOKE ALL ON FUNCTION public.add_note_seconds(UUID, INTEGER) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.add_note_seconds(UUID, INTEGER) FROM anon;
REVOKE ALL ON FUNCTION public.add_note_seconds(UUID, INTEGER) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.add_note_seconds(UUID, INTEGER) TO service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 6. materials.source GAINS 'note'
-- ═══════════════════════════════════════════════════════════════════════════
--
-- 079 pinned this to ('upload','topic','url'). Without widening it, converting
-- a note to a material fails the CHECK on insert.

ALTER TABLE public.materials
  DROP CONSTRAINT IF EXISTS materials_source_check;

ALTER TABLE public.materials
  ADD CONSTRAINT materials_source_check
  CHECK (source IN ('upload', 'topic', 'url', 'note'));


-- ═══════════════════════════════════════════════════════════════════════════
-- 7. CONSENT
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Recording is not always somebody else's business to allow: a lecturer may
-- forbid it, and a ward round transcript can carry patient names, bed numbers
-- and diagnoses that a student has no lawful basis to hold. The app shows a
-- one-time interstitial before the first recording — what gets sent, what is
-- kept, whose permission to check — and stamps this when they acknowledge it.
-- NULL means they have never been shown it.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS notes_consent_at TIMESTAMPTZ;
