-- ============================================================
-- Migration 036: Engagement tracking — session time & feature usage
-- ============================================================

-- ── App Sessions ─────────────────────────────────────────────────────────────
-- One row per foreground session (app open → app background/close).
CREATE TABLE public.app_sessions (
  id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         UUID        NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  started_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  ended_at        TIMESTAMPTZ,
  duration_seconds INTEGER   GENERATED ALWAYS AS (
    CASE
      WHEN ended_at IS NOT NULL
        THEN EXTRACT(EPOCH FROM (ended_at - started_at))::INTEGER
      ELSE NULL
    END
  ) STORED,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_app_sessions_user_id     ON public.app_sessions (user_id);
CREATE INDEX idx_app_sessions_started_at  ON public.app_sessions (started_at DESC);

ALTER TABLE public.app_sessions ENABLE ROW LEVEL SECURITY;

-- Users can insert their own sessions
CREATE POLICY "Users can insert own sessions"
  ON public.app_sessions FOR INSERT
  TO authenticated
  WITH CHECK (user_id = auth.uid());

-- Users can update their own sessions (to write ended_at)
CREATE POLICY "Users can update own sessions"
  ON public.app_sessions FOR UPDATE
  TO authenticated
  USING (user_id = auth.uid());

-- Users can read their own sessions
CREATE POLICY "Users can read own sessions"
  ON public.app_sessions FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

-- Admin full access
CREATE POLICY "Admins can manage all sessions"
  ON public.app_sessions FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role = 'admin'
    )
  );

-- ── Feature Events ────────────────────────────────────────────────────────────
-- One row each time a user visits a feature area.
-- feature values: home | materials | practice | flashcards | mcq |
--                 fill_blank | summary | social | profile | chat |
--                 challenge | quiz_room
CREATE TABLE public.feature_events (
  id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID        NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  feature     TEXT        NOT NULL,
  visited_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_feature_events_user_id    ON public.feature_events (user_id);
CREATE INDEX idx_feature_events_visited_at ON public.feature_events (visited_at DESC);
CREATE INDEX idx_feature_events_feature    ON public.feature_events (feature);

ALTER TABLE public.feature_events ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can insert own feature events"
  ON public.feature_events FOR INSERT
  TO authenticated
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "Users can read own feature events"
  ON public.feature_events FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

CREATE POLICY "Admins can manage all feature events"
  ON public.feature_events FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles
      WHERE id = auth.uid() AND role = 'admin'
    )
  );
