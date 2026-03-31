-- ============================================================
-- Migration 018: Live Challenge Sessions
-- ============================================================

CREATE TABLE public.challenge_sessions (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  challenger_id       UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  opponent_id         UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  topic               TEXT,                          -- free-text topic (null if material-based)
  material_id         UUID REFERENCES public.materials(id) ON DELETE SET NULL,
  material_title      TEXT,
  question_count      INTEGER NOT NULL DEFAULT 5,
  time_per_question   INTEGER NOT NULL DEFAULT 15,   -- seconds
  status              TEXT NOT NULL DEFAULT 'pending'
                        CHECK (status IN ('pending','active','completed','expired','declined')),
  current_question_index INTEGER NOT NULL DEFAULT 0,
  started_at          TIMESTAMPTZ,
  expires_at          TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '4 minutes'),
  completed_at        TIMESTAMPTZ,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (challenger_id <> opponent_id),
  CHECK (question_count BETWEEN 1 AND 20),
  CHECK (time_per_question BETWEEN 5 AND 60),
  CHECK (
    (topic IS NOT NULL AND material_id IS NULL)
    OR
    (topic IS NULL AND material_id IS NOT NULL)
  )
);

CREATE TABLE public.challenge_questions (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id      UUID NOT NULL REFERENCES public.challenge_sessions(id) ON DELETE CASCADE,
  index           INTEGER NOT NULL,
  question        TEXT NOT NULL,
  options         JSONB NOT NULL,      -- ["A. ...", "B. ...", "C. ...", "D. ..."]
  correct_index   INTEGER NOT NULL,
  explanation     TEXT,
  UNIQUE(session_id, index)
);

CREATE TABLE public.challenge_answers (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id      UUID NOT NULL REFERENCES public.challenge_sessions(id) ON DELETE CASCADE,
  question_id     UUID NOT NULL REFERENCES public.challenge_questions(id) ON DELETE CASCADE,
  user_id         UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  selected_index  INTEGER NOT NULL,
  is_correct      BOOLEAN NOT NULL,
  time_taken_ms   INTEGER NOT NULL,
  points          INTEGER NOT NULL DEFAULT 0,
  answered_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE(session_id, question_id, user_id)
);

-- Indexes
CREATE INDEX idx_challenge_sessions_challenger ON public.challenge_sessions(challenger_id);
CREATE INDEX idx_challenge_sessions_opponent ON public.challenge_sessions(opponent_id);
CREATE INDEX idx_challenge_questions_session ON public.challenge_questions(session_id, index);
CREATE INDEX idx_challenge_answers_session ON public.challenge_answers(session_id, user_id);

-- RLS
ALTER TABLE public.challenge_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.challenge_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.challenge_answers ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Participants can view their sessions"
  ON public.challenge_sessions FOR SELECT
  USING (auth.uid() = challenger_id OR auth.uid() = opponent_id);

CREATE POLICY "Challenger can create session"
  ON public.challenge_sessions FOR INSERT
  WITH CHECK (auth.uid() = challenger_id);

CREATE POLICY "Participants can update session"
  ON public.challenge_sessions FOR UPDATE
  USING (auth.uid() = challenger_id OR auth.uid() = opponent_id);

CREATE POLICY "Participants can view questions"
  ON public.challenge_questions FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.challenge_sessions s
      WHERE s.id = session_id
        AND (s.challenger_id = auth.uid() OR s.opponent_id = auth.uid())
    )
  );

CREATE POLICY "Service can insert questions"
  ON public.challenge_questions FOR INSERT
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.challenge_sessions s
      WHERE s.id = session_id
        AND s.challenger_id = auth.uid()
    )
  );

CREATE POLICY "Participants can view answers"
  ON public.challenge_answers FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.challenge_sessions s
      WHERE s.id = session_id
        AND (s.challenger_id = auth.uid() OR s.opponent_id = auth.uid())
    )
  );

CREATE POLICY "Users can insert own answers"
  ON public.challenge_answers FOR INSERT
  WITH CHECK (auth.uid() = user_id);

-- Auto-expire pending sessions (called by a cron or checked client-side)
CREATE OR REPLACE FUNCTION public.expire_challenge_sessions()
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE public.challenge_sessions
  SET status = 'expired'
  WHERE status = 'pending'
    AND expires_at < NOW();
$$;
