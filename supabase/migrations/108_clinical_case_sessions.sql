-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 108: Clinical case sessions — the runtime
-- ─────────────────────────────────────────────────────────────────────────────
--
-- One row per attempt at a case, plus the transcript it is marked from.
--
-- THE SERVER OWNS THE TRANSCRIPT. This is the one place the feature must not
-- copy `chat.py`, where the client sends `history` back with every request.
-- There the history is context; here it is the EVIDENCE THE MARK IS COMPUTED
-- FROM. A client that supplies its own transcript can claim to have asked
-- anything. So the request body carries one utterance and an idempotency key,
-- and every turn, every matched rubric id and every score is written here by
-- the backend under the service role.
--
-- Three more decisions worth recording:
--
--   * `revision_id` is pinned at start. A case republished mid-session must not
--     move the mark scheme underneath a student who is halfway through it.
--
--   * `matched_rubric` is withheld from the client while the session is live.
--     It is the answer key in progress: knowing you have not been credited for
--     "asked about the scrotum" tells you to go and examine the scrotum.
--
--   * Quota is charged ONCE, at start. No other endpoint checks it. A 402 forty
--     minutes into a clerking would destroy forty minutes of work; cost is
--     bounded by the circuit breakers on this row instead.
--
-- Depends on: 001 (profiles), 007 (subscription_plans, usage_tracking),
--             005 (public.is_admin), 107 (clinical_cases, revisions).
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. THE SESSION
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.clinical_case_sessions (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  case_id       UUID NOT NULL REFERENCES public.clinical_cases(id) ON DELETE RESTRICT,

  -- Pinned at start, never updated. ON DELETE RESTRICT on both: a case with
  -- sessions against it is history, and history does not get deleted.
  revision_id   UUID NOT NULL REFERENCES public.clinical_case_revisions(id) ON DELETE RESTRICT,

  -- Idempotent resume. Students clerk on hospital wifi between ward rounds, so
  -- a dropped connection retrying `start` must not mint a second session and
  -- burn a second quota unit. Same shape as notes.client_note_id.
  client_session_id TEXT CHECK (client_session_id IS NULL
                                OR char_length(client_session_id) BETWEEN 8 AND 64),

  phase         TEXT NOT NULL DEFAULT 'biodata'
                  CHECK (phase IN ('biodata', 'presenting_complaint', 'hpc',
                                   'systemic_review', 'past_history', 'drug_history',
                                   'family_history', 'social_history', 'summary',
                                   'examination', 'differential', 'investigations',
                                   'management', 'presentation', 'viva', 'report')),

  status        TEXT NOT NULL DEFAULT 'active'
                  CHECK (status IN ('active', 'completed', 'abandoned', 'expired')),

  -- The coverage map: {rubric_id: {confidence, evidence, source, at}}. Server
  -- owned, never sent to the client before `report`.
  matched_rubric JSONB NOT NULL DEFAULT '{}'::jsonb,

  -- Penalties triggered, judged items the student actually submitted, and the
  -- judge's verdicts. Each feeds score_session() unchanged.
  penalties     JSONB NOT NULL DEFAULT '[]'::jsonb,
  submissions   JSONB NOT NULL DEFAULT '[]'::jsonb,
  judge_verdicts JSONB NOT NULL DEFAULT '[]'::jsonb,

  -- The finished ScoreCard. NULL until the session is scored.
  score         JSONB,
  percent       NUMERIC(5,2) CHECK (percent IS NULL OR percent BETWEEN 0 AND 100),
  outcome       TEXT CHECK (outcome IS NULL
                            OR outcome IN ('distinction', 'pass', 'borderline', 'fail')),
  scoring_version INTEGER,

  -- Circuit breakers, not meters. Hitting one does not 402 — it advances the
  -- phase with a fixed system turn ("The consultant is waiting."), which is both
  -- a cost ceiling and realistic exam pressure.
  turn_count      INTEGER NOT NULL DEFAULT 0 CHECK (turn_count >= 0),
  llm_call_count  INTEGER NOT NULL DEFAULT 0 CHECK (llm_call_count >= 0),

  -- Deepgram is billed by the minute, so this is the real cost meter. Written
  -- by the backend as audio is streamed.
  audio_seconds   INTEGER NOT NULL DEFAULT 0 CHECK (audio_seconds >= 0),

  -- How many rendered turns the leak check rejected. Non-zero on a published
  -- case is a prompt bug, and this is how it is noticed.
  leak_rejections INTEGER NOT NULL DEFAULT 0 CHECK (leak_rejections >= 0),

  started_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  last_turn_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at  TIMESTAMPTZ,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  UNIQUE (user_id, client_session_id)
);

CREATE INDEX IF NOT EXISTS idx_case_sessions_user
  ON public.clinical_case_sessions (user_id, started_at DESC);

-- Backs the "resume where you left off" card on the home screen.
CREATE INDEX IF NOT EXISTS idx_case_sessions_resumable
  ON public.clinical_case_sessions (user_id, last_turn_at DESC)
  WHERE status = 'active';

CREATE INDEX IF NOT EXISTS idx_case_sessions_case
  ON public.clinical_case_sessions (case_id, started_at DESC);

-- For the admin dashboard: published cases whose sessions are rejecting
-- rendered turns.
CREATE INDEX IF NOT EXISTS idx_case_sessions_leaky
  ON public.clinical_case_sessions (revision_id)
  WHERE leak_rejections > 0;


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. THE TRANSCRIPT
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.clinical_case_turns (
  -- BIGSERIAL, not UUID, for the same reason chat_history has it: turns are
  -- read in insertion order and both halves of an exchange are written in one
  -- statement, so they share a created_at and only the id orders them.
  id            BIGSERIAL PRIMARY KEY,
  session_id    UUID NOT NULL REFERENCES public.clinical_case_sessions(id) ON DELETE CASCADE,

  role          TEXT NOT NULL
                  CHECK (role IN ('student', 'patient', 'consultant', 'system', 'finding')),
  phase         TEXT NOT NULL,
  content       TEXT NOT NULL,

  -- Where the text came from. 'verbatim' is a blueprint string returned with no
  -- model call; 'model' was generated and passed the leak check; 'template' was
  -- generated, FAILED the leak check, and fell back to blueprint text. The
  -- proportion of 'model' is the answer to "how much clinical text did a model
  -- actually write", which is a question this product has to be able to answer.
  render_source TEXT CHECK (render_source IS NULL
                            OR render_source IN ('verbatim', 'model', 'template')),

  -- Rubric ids this turn was credited with, and how. Kept per turn as well as
  -- aggregated on the session so the report can show WHICH utterance earned
  -- WHICH mark — the thing that makes a disputed score checkable.
  matched_rubric_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
  match_source  TEXT CHECK (match_source IS NULL
                            OR match_source IN ('cue', 'classifier', 'picker', 'none')),

  -- What the recogniser heard, and how sure it was. Retained because a mark
  -- lost to a mis-transcription is the worst failure this feature has, and
  -- without the confidence there is no way to find them in aggregate.
  asr_confidence NUMERIC(4,3) CHECK (asr_confidence IS NULL
                                     OR asr_confidence BETWEEN 0 AND 1),
  audio_path    TEXT,

  -- Set by the student when they say "I did ask that". The only drift signal
  -- that will ever exist for real Nigerian phrasing, and it costs one boolean.
  disputed      BOOLEAN NOT NULL DEFAULT FALSE,
  dispute_note  TEXT,

  -- Idempotent retry of a turn over flaky wifi.
  client_turn_id TEXT,

  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_case_turns_session
  ON public.clinical_case_turns (session_id, id);

CREATE UNIQUE INDEX IF NOT EXISTS idx_case_turns_client_id
  ON public.clinical_case_turns (session_id, client_turn_id)
  WHERE client_turn_id IS NOT NULL;

-- The dispute queue, and the ASR-drift corpus.
CREATE INDEX IF NOT EXISTS idx_case_turns_disputed
  ON public.clinical_case_turns (created_at DESC)
  WHERE disputed;


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. ROW LEVEL SECURITY
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Read your own, write nothing. There is no INSERT or UPDATE policy for either
-- table, deliberately: every row is minted by the backend with the service role.
-- A client that could insert a session could start one without passing the
-- quota check; a client that could insert a turn could write its own transcript
-- and be marked on it.

ALTER TABLE public.clinical_case_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinical_case_turns    ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "case_sessions_select_own" ON public.clinical_case_sessions;
CREATE POLICY "case_sessions_select_own" ON public.clinical_case_sessions
  FOR SELECT USING (auth.uid() = user_id OR public.is_admin());

DROP POLICY IF EXISTS "case_turns_select_own" ON public.clinical_case_turns;
CREATE POLICY "case_turns_select_own" ON public.clinical_case_turns
  FOR SELECT USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.clinical_case_sessions s
      WHERE s.id = clinical_case_turns.session_id
        AND s.user_id = auth.uid()
    )
  );

-- The one thing a student may write: "I did ask that." Scoped by the column
-- guard below to the dispute columns alone.
DROP POLICY IF EXISTS "case_turns_dispute_own" ON public.clinical_case_turns;
CREATE POLICY "case_turns_dispute_own" ON public.clinical_case_turns
  FOR UPDATE USING (
    EXISTS (
      SELECT 1 FROM public.clinical_case_sessions s
      WHERE s.id = clinical_case_turns.session_id
        AND s.user_id = auth.uid()
    )
  ) WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.clinical_case_sessions s
      WHERE s.id = clinical_case_turns.session_id
        AND s.user_id = auth.uid()
    )
  );


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. COLUMN GUARDS
-- ═══════════════════════════════════════════════════════════════════════════
--
-- RLS has no column granularity, so without these a student who can UPDATE a
-- row can set their own score. Service contexts short-circuit, everyone else
-- gets every server-owned column pinned back to its old value.
--
-- `public.is_service_context()` rather than 105's bare
-- `auth.role() = 'service_role'`: under pg_cron there is no API role and no JWT
-- claims, so the bare check is FALSE and the restrictive branch would pin
-- `status` back — expire_stale_case_sessions() below would report rows updated
-- and change nothing at all. 080's helper treats "no role and no claims" as the
-- trusted context it is, and still refuses anon and authenticated.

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

  -- Everything below is the mark or the evidence for it.
  NEW.user_id         := OLD.user_id;
  NEW.case_id         := OLD.case_id;
  NEW.revision_id     := OLD.revision_id;
  NEW.client_session_id := OLD.client_session_id;
  NEW.phase           := OLD.phase;
  NEW.status          := OLD.status;
  NEW.matched_rubric  := OLD.matched_rubric;
  NEW.penalties       := OLD.penalties;
  NEW.submissions     := OLD.submissions;
  NEW.judge_verdicts  := OLD.judge_verdicts;
  NEW.score           := OLD.score;
  NEW.percent         := OLD.percent;
  NEW.outcome         := OLD.outcome;
  NEW.scoring_version := OLD.scoring_version;
  NEW.turn_count      := OLD.turn_count;
  NEW.llm_call_count  := OLD.llm_call_count;
  NEW.audio_seconds   := OLD.audio_seconds;
  NEW.leak_rejections := OLD.leak_rejections;
  NEW.started_at      := OLD.started_at;
  NEW.last_turn_at    := OLD.last_turn_at;
  NEW.completed_at    := OLD.completed_at;
  NEW.created_at      := OLD.created_at;
  NEW.updated_at      := NOW();

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_case_sessions_guard ON public.clinical_case_sessions;
CREATE TRIGGER trg_case_sessions_guard
  BEFORE UPDATE ON public.clinical_case_sessions
  FOR EACH ROW EXECUTE FUNCTION public.clinical_case_sessions_guard();


CREATE OR REPLACE FUNCTION public.clinical_case_turns_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.is_service_context() THEN
    RETURN NEW;
  END IF;

  -- A student may raise a dispute and nothing else. In particular they may not
  -- edit `content` — the transcript is what the mark was computed from.
  NEW.session_id         := OLD.session_id;
  NEW.role               := OLD.role;
  NEW.phase              := OLD.phase;
  NEW.content            := OLD.content;
  NEW.render_source      := OLD.render_source;
  NEW.matched_rubric_ids := OLD.matched_rubric_ids;
  NEW.match_source       := OLD.match_source;
  NEW.asr_confidence     := OLD.asr_confidence;
  NEW.audio_path         := OLD.audio_path;
  NEW.client_turn_id     := OLD.client_turn_id;
  NEW.created_at         := OLD.created_at;

  IF NEW.dispute_note IS NOT NULL AND char_length(NEW.dispute_note) > 2000 THEN
    RAISE EXCEPTION 'dispute_note is too long.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_case_turns_guard ON public.clinical_case_turns;
CREATE TRIGGER trg_case_turns_guard
  BEFORE UPDATE ON public.clinical_case_turns
  FOR EACH ROW EXECUTE FUNCTION public.clinical_case_turns_guard();


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. PLAN LIMIT: CASE SESSIONS PER MONTH
-- ═══════════════════════════════════════════════════════════════════════════
--
-- A conversational session is the most expensive thing in the app by an order
-- of magnitude — Deepgram streaming in and Aura out, not the handful of Gemini
-- calls. Pre-generated audio takes the common path to free, but the student's
-- own speech is metered per minute whatever we do. So unlike topic quizzes,
-- where the quota guards the upload paywall, this one is also a margin control.
--
-- -1 = unlimited, as everywhere else in this table.

ALTER TABLE public.subscription_plans
  ADD COLUMN IF NOT EXISTS clinical_cases_per_month INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.usage_tracking
  ADD COLUMN IF NOT EXISTS clinical_cases_used INTEGER NOT NULL DEFAULT 0;

-- One free case a month is enough to feel the whole thing work end to end —
-- clerk, present, get marked — and not enough to revise on.
UPDATE public.subscription_plans SET clinical_cases_per_month = 1  WHERE id = 'free';
UPDATE public.subscription_plans SET clinical_cases_per_month = 4  WHERE id = 'standard';
UPDATE public.subscription_plans SET clinical_cases_per_month = 12 WHERE id = 'premium';


CREATE OR REPLACE FUNCTION public.increment_clinical_case_count(
  p_user_id UUID,
  p_cap     INTEGER DEFAULT NULL
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_month DATE := DATE_TRUNC('month', NOW())::DATE;
  v_used  INTEGER;
BEGIN
  -- The cap is re-checked here, inside the same statement that increments, so
  -- two `start` calls racing cannot both pass a check done in Python and both
  -- get a session. -1 means unlimited; NULL means the caller already decided.
  IF p_cap IS NOT NULL AND p_cap >= 0 THEN
    SELECT clinical_cases_used INTO v_used
    FROM public.usage_tracking
    WHERE user_id = p_user_id AND month = v_month
    FOR UPDATE;

    IF COALESCE(v_used, 0) >= p_cap THEN
      RETURN -1;   -- caller turns this into the same 402 the Python gate raises
    END IF;
  END IF;

  INSERT INTO public.usage_tracking (user_id, month, clinical_cases_used)
  VALUES (p_user_id, v_month, 1)
  ON CONFLICT (user_id, month)
  DO UPDATE SET
    clinical_cases_used = public.usage_tracking.clinical_cases_used + 1,
    updated_at          = NOW()
  RETURNING clinical_cases_used INTO v_used;

  RETURN v_used;
END;
$$;

REVOKE ALL ON FUNCTION public.increment_clinical_case_count(UUID, INTEGER) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.increment_clinical_case_count(UUID, INTEGER) FROM anon;
REVOKE ALL ON FUNCTION public.increment_clinical_case_count(UUID, INTEGER) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.increment_clinical_case_count(UUID, INTEGER) TO service_role;


-- Give the unit back when a session dies before it was ever a session. Without
-- this, a Free user's one monthly case is eaten by a dropped connection at
-- start — the single most predictable support complaint this feature has.
CREATE OR REPLACE FUNCTION public.refund_clinical_case_count(p_user_id UUID)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_month DATE := DATE_TRUNC('month', NOW())::DATE;
  v_used  INTEGER;
BEGIN
  UPDATE public.usage_tracking
     SET clinical_cases_used = GREATEST(0, clinical_cases_used - 1),
         updated_at          = NOW()
   WHERE user_id = p_user_id AND month = v_month
  RETURNING clinical_cases_used INTO v_used;

  RETURN COALESCE(v_used, 0);
END;
$$;

REVOKE ALL ON FUNCTION public.refund_clinical_case_count(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.refund_clinical_case_count(UUID) FROM anon;
REVOKE ALL ON FUNCTION public.refund_clinical_case_count(UUID) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.refund_clinical_case_count(UUID) TO service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 6. STALE SESSIONS
-- ═══════════════════════════════════════════════════════════════════════════
--
-- A clerking abandoned on a ward stays 'active' forever and sits on the resume
-- card. Closed on a sweep rather than a timer per session.

CREATE OR REPLACE FUNCTION public.expire_stale_case_sessions(p_hours INTEGER DEFAULT 48)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INTEGER;
BEGIN
  UPDATE public.clinical_case_sessions
     SET status = 'expired', updated_at = NOW()
   WHERE status = 'active'
     AND last_turn_at < NOW() - make_interval(hours => GREATEST(1, p_hours));
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.expire_stale_case_sessions(INTEGER) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.expire_stale_case_sessions(INTEGER) FROM anon;
REVOKE ALL ON FUNCTION public.expire_stale_case_sessions(INTEGER) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.expire_stale_case_sessions(INTEGER) TO service_role;
