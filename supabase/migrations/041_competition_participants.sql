-- ============================================================
-- Migration 041: Competition participants + attempts
-- Students joining and taking competitions
-- ============================================================

-- 1. Who has joined a competition
CREATE TABLE public.competition_participants (
  competition_id UUID NOT NULL REFERENCES public.competitions(id) ON DELETE CASCADE,
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  joined_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (competition_id, user_id)
);

CREATE INDEX idx_comp_participants_competition_id ON public.competition_participants (competition_id);
CREATE INDEX idx_comp_participants_user_id        ON public.competition_participants (user_id);

-- 2. One attempt per student per competition
CREATE TABLE public.competition_attempts (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id  UUID NOT NULL REFERENCES public.competitions(id) ON DELETE CASCADE,
  user_id         UUAID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  -- question_order: array of competition_question IDs in the order presented to this student
  question_order  JSONB NOT NULL DEFAULT '[]',
  -- answers: [{question_id, selected_option, is_correct, time_taken_ms}]
  answers         JSONB NOT NULL DEFAULT '[]',
  started_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  submitted_at    TIMESTAMPTZ,
  score           INTEGER NOT NULL DEFAULT 0,
  is_complete     BOOLEAN NOT NULL DEFAULT FALSE,
  UNIQUE (competition_id, user_id)
);

CREATE INDEX idx_comp_attempts_competition_id ON public.competition_attempts (competition_id);
CREATE INDEX idx_comp_attempts_user_id        ON public.competition_attempts (user_id);
-- Leaderboard query index
CREATE INDEX idx_comp_attempts_leaderboard    ON public.competition_attempts (competition_id, score DESC)
  WHERE is_complete = TRUE;

-- ─── Amend competition RLS to allow students to read published/live/ended ─────
-- Drop existing select policy and replace it
DROP POLICY IF EXISTS "comp_select" ON public.competitions;

CREATE POLICY "comp_select"
  ON public.competitions FOR SELECT
  USING (
    public.is_platform_admin()
    OR public.has_org_role(org_id, 'viewer')
    OR status IN ('published', 'live', 'ended')   -- any authenticated user can see these
  );

-- Students can also read questions for published/live competitions
-- (The existing comp_q_select already allows this — no change needed)

-- ─── RLS: competition_participants ────────────────────────────────────────────
ALTER TABLE public.competition_participants ENABLE ROW LEVEL SECURITY;

-- Anyone can see who's joined (useful for participant count)
CREATE POLICY "participant_select"
  ON public.competition_participants FOR SELECT
  USING (auth.uid() IS NOT NULL);

-- Students can join published/live competitions (one row per user)
CREATE POLICY "participant_insert"
  ON public.competition_participants FOR INSERT
  WITH CHECK (
    user_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND c.status IN ('published', 'live')
    )
  );

-- Students can remove themselves
CREATE POLICY "participant_delete_self"
  ON public.competition_participants FOR DELETE
  USING (user_id = auth.uid());

-- ─── RLS: competition_attempts ────────────────────────────────────────────────
ALTER TABLE public.competition_attempts ENABLE ROW LEVEL SECURITY;

-- Students see only their own attempt during the competition;
-- everyone can see complete attempts (for leaderboard)
CREATE POLICY "attempt_select"
  ON public.competition_attempts FOR SELECT
  USING (
    user_id = auth.uid()
    OR is_complete = TRUE
    OR public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND public.has_org_role(c.org_id, 'viewer')
    )
  );

-- Students can start an attempt (one per competition enforced by UNIQUE)
CREATE POLICY "attempt_insert"
  ON public.competition_attempts FOR INSERT
  WITH CHECK (
    user_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id AND c.status IN ('published', 'live')
    )
    AND EXISTS (
      SELECT 1 FROM public.competition_participants p
      WHERE p.competition_id = competition_id AND p.user_id = auth.uid()
    )
  );

-- Students can update their own attempt (saving answers, submitting)
CREATE POLICY "attempt_update_self"
  ON public.competition_attempts FOR UPDATE
  USING (user_id = auth.uid() AND is_complete = FALSE)
  WITH CHECK (user_id = auth.uid());

-- ─── Leaderboard view ────────────────────────────────────────────────────────
CREATE VIEW public.competition_leaderboard AS
SELECT
  a.competition_id,
  a.user_id,
  p.display_name,
  p.avatar_url,
  a.score,
  a.submitted_at,
  RANK() OVER (
    PARTITION BY a.competition_id
    ORDER BY a.score DESC, a.submitted_at ASC
  ) AS rank
FROM public.competition_attempts a
JOIN public.profiles p ON p.id = a.user_id
WHERE a.is_complete = TRUE;

-- Participant count helper view
CREATE VIEW public.competition_participant_counts AS
SELECT competition_id, COUNT(*)::INTEGER AS participant_count
FROM public.competition_participants
GROUP BY competition_id;
