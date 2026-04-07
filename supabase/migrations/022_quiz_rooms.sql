-- ============================================================
-- Migration 022: Multiplayer Quiz Rooms
-- One host creates a room, unlimited players join by code or link.
-- Supports both registered users and guests (no account needed).
-- Idempotent: safe to run multiple times.
-- ============================================================

-- ── Room code generator ───────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.generate_room_code()
RETURNS TEXT LANGUAGE plpgsql AS $$
DECLARE
  chars TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  code  TEXT := 'QUIZ-';
  i     INT;
BEGIN
  FOR i IN 1..4 LOOP
    code := code || substr(chars, floor(random() * length(chars) + 1)::int, 1);
  END LOOP;
  RETURN code;
END;
$$;

-- ── quiz_rooms ────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.quiz_rooms (
  id                UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  host_id           UUID    NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  code              TEXT    UNIQUE NOT NULL DEFAULT public.generate_room_code(),
  share_token       TEXT    UNIQUE NOT NULL DEFAULT gen_random_uuid()::TEXT,
  topic             TEXT,
  material_id       UUID    REFERENCES public.materials(id) ON DELETE SET NULL,
  material_title    TEXT,
  question_count    INTEGER NOT NULL DEFAULT 5
                      CHECK (question_count BETWEEN 1 AND 20),
  time_per_question INTEGER NOT NULL DEFAULT 15
                      CHECK (time_per_question BETWEEN 5 AND 60),
  status            TEXT    NOT NULL DEFAULT 'lobby'
                      CHECK (status IN ('lobby', 'active', 'completed', 'expired')),
  max_players       INTEGER NOT NULL DEFAULT 20,
  started_at        TIMESTAMPTZ,
  completed_at      TIMESTAMPTZ,
  expires_at        TIMESTAMPTZ DEFAULT (NOW() + INTERVAL '2 hours'),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (
    (topic IS NOT NULL AND material_id IS NULL) OR
    (topic IS NULL    AND material_id IS NOT NULL)
  )
);

-- ── quiz_room_players ─────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.quiz_room_players (
  id           UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id      UUID    NOT NULL REFERENCES public.quiz_rooms(id) ON DELETE CASCADE,
  user_id      UUID    REFERENCES public.profiles(id) ON DELETE CASCADE,
  guest_name   TEXT,
  guest_token  TEXT    UNIQUE DEFAULT gen_random_uuid()::TEXT,
  display_name TEXT    NOT NULL,
  avatar_url   TEXT,
  score        INTEGER NOT NULL DEFAULT 0,
  rank         INTEGER,
  finished     BOOLEAN NOT NULL DEFAULT false,
  joined_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (room_id, user_id),
  CHECK (user_id IS NOT NULL OR guest_name IS NOT NULL)
);

-- ── quiz_room_questions ───────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.quiz_room_questions (
  id            UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id       UUID    NOT NULL REFERENCES public.quiz_rooms(id) ON DELETE CASCADE,
  index         INTEGER NOT NULL,
  question      TEXT    NOT NULL,
  options       JSONB   NOT NULL,
  correct_index INTEGER NOT NULL,
  explanation   TEXT,
  UNIQUE (room_id, index)
);

-- ── quiz_room_answers ─────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.quiz_room_answers (
  id             UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id        UUID    NOT NULL REFERENCES public.quiz_rooms(id) ON DELETE CASCADE,
  player_id      UUID    NOT NULL REFERENCES public.quiz_room_players(id) ON DELETE CASCADE,
  question_index INTEGER NOT NULL,
  selected_index INTEGER NOT NULL,
  is_correct     BOOLEAN NOT NULL,
  time_taken_ms  INTEGER NOT NULL,
  points         INTEGER NOT NULL DEFAULT 0,
  answered_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (room_id, player_id, question_index)
);

-- ── Indexes ───────────────────────────────────────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_quiz_rooms_code        ON public.quiz_rooms(code);
CREATE INDEX IF NOT EXISTS idx_quiz_rooms_host        ON public.quiz_rooms(host_id);
CREATE INDEX IF NOT EXISTS idx_quiz_rooms_share_token ON public.quiz_rooms(share_token);
CREATE INDEX IF NOT EXISTS idx_quiz_rooms_status      ON public.quiz_rooms(status, expires_at);

CREATE INDEX IF NOT EXISTS idx_quiz_room_players_room ON public.quiz_room_players(room_id);
CREATE INDEX IF NOT EXISTS idx_quiz_room_players_user ON public.quiz_room_players(user_id);

CREATE INDEX IF NOT EXISTS idx_quiz_room_questions_room ON public.quiz_room_questions(room_id, index);
CREATE INDEX IF NOT EXISTS idx_quiz_room_answers_room   ON public.quiz_room_answers(room_id, player_id);

-- ── RLS ───────────────────────────────────────────────────────────────────────
ALTER TABLE public.quiz_rooms          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_room_players   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_room_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_room_answers   ENABLE ROW LEVEL SECURITY;

-- Drop and recreate policies so re-runs are safe
DO $$ BEGIN
  DROP POLICY IF EXISTS "Host can manage room"           ON public.quiz_rooms;
  DROP POLICY IF EXISTS "Players can view their room"    ON public.quiz_rooms;

  DROP POLICY IF EXISTS "Authenticated users can join a room"   ON public.quiz_room_players;
  DROP POLICY IF EXISTS "Players can view all players in room"  ON public.quiz_room_players;
  DROP POLICY IF EXISTS "Players can update own row"            ON public.quiz_room_players;

  DROP POLICY IF EXISTS "Players can view questions"    ON public.quiz_room_questions;

  DROP POLICY IF EXISTS "Players can submit answers"    ON public.quiz_room_answers;
  DROP POLICY IF EXISTS "Players can view answers"      ON public.quiz_room_answers;
END $$;

-- quiz_rooms
CREATE POLICY "Host can manage room"
  ON public.quiz_rooms FOR ALL
  USING (auth.uid() = host_id)
  WITH CHECK (auth.uid() = host_id);

CREATE POLICY "Players can view their room"
  ON public.quiz_rooms FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.quiz_room_players p
      WHERE p.room_id = id AND p.user_id = auth.uid()
    )
  );

-- quiz_room_players
CREATE POLICY "Authenticated users can join a room"
  ON public.quiz_room_players FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Players can view all players in room"
  ON public.quiz_room_players FOR SELECT
  USING (
    user_id = auth.uid() OR
    EXISTS (
      SELECT 1 FROM public.quiz_rooms r
      WHERE r.id = room_id AND (
        r.host_id = auth.uid() OR
        EXISTS (
          SELECT 1 FROM public.quiz_room_players p2
          WHERE p2.room_id = r.id AND p2.user_id = auth.uid()
        )
      )
    )
  );

CREATE POLICY "Players can update own row"
  ON public.quiz_room_players FOR UPDATE
  USING (user_id = auth.uid());

-- quiz_room_questions
CREATE POLICY "Players can view questions"
  ON public.quiz_room_questions FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.quiz_rooms r
      WHERE r.id = room_id
        AND r.status IN ('active', 'completed')
        AND (
          r.host_id = auth.uid() OR
          EXISTS (
            SELECT 1 FROM public.quiz_room_players p
            WHERE p.room_id = r.id AND p.user_id = auth.uid()
          )
        )
    )
  );

-- quiz_room_answers
CREATE POLICY "Players can submit answers"
  ON public.quiz_room_answers FOR INSERT
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.quiz_room_players p
      WHERE p.id = player_id AND p.user_id = auth.uid()
    )
  );

CREATE POLICY "Players can view answers"
  ON public.quiz_room_answers FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.quiz_rooms r
      WHERE r.id = room_id AND (
        r.host_id = auth.uid() OR
        EXISTS (
          SELECT 1 FROM public.quiz_room_players p
          WHERE p.room_id = r.id AND p.user_id = auth.uid()
        )
      )
    )
  );

-- ── Helper functions ──────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.refresh_room_player_score(p_player_id UUID)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE quiz_room_players
  SET score = (
    SELECT COALESCE(SUM(points), 0)
    FROM quiz_room_answers
    WHERE player_id = p_player_id
  )
  WHERE id = p_player_id;
$$;

CREATE OR REPLACE FUNCTION public.finalize_room_ranks(p_room_id UUID)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE quiz_room_players p
  SET rank = r.rank
  FROM (
    SELECT id, ROW_NUMBER() OVER (ORDER BY score DESC, joined_at ASC) AS rank
    FROM quiz_room_players
    WHERE room_id = p_room_id
  ) r
  WHERE p.id = r.id;
$$;

-- ── Realtime ──────────────────────────────────────────────────────────────────
DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.quiz_rooms;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.quiz_room_players;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.quiz_room_answers;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
