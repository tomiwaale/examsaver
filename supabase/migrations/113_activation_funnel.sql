-- ============================================================
-- Migration 113: Activation funnel.
--
-- Two gaps behind the "63% of signups never earn a single XP" number:
--
-- 1. Onboarding asked for a goal and subjects and then threw both away —
--    nothing was persisted, so nothing downstream could personalise the
--    first session. `profiles.study_goal` / `profiles.study_subjects` hold
--    them now. They are plain self-writable columns (profiles carries
--    "Users can update own profile" from 001); both are the user's own
--    description of themselves, so there is nothing to protect.
--
-- 2. There was no way to see WHERE new users stop. `funnel_events` records
--    the steps from the first onboarding screen to the first finished quiz.
--    Onboarding runs before an account exists, so rows are keyed by a
--    per-install `device_id` and pick up `user_id` once the user has one;
--    the funnel joins on device_id so pre- and post-signup steps line up.
--
--    Anon may insert — the first two steps happen signed out, and those are
--    exactly the users the CSV export can't see. The table is write-only
--    from clients (no SELECT policy): event names are pinned to a fixed list
--    and props are size-capped, so the worst a scripted client can do is add
--    noise to its own device's row count.
--
-- admin_activation_funnel() is the read side, service-role only, used by the
-- admin analytics page. It also reports push-token coverage for the same
-- signup window: the Settings toggles default to on, but a toggle says
-- nothing about whether the OS/browser ever granted permission.
-- ============================================================

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS study_goal text,
  ADD COLUMN IF NOT EXISTS study_subjects text[];

ALTER TABLE public.profiles
  DROP CONSTRAINT IF EXISTS profiles_study_goal_check,
  ADD CONSTRAINT profiles_study_goal_check
    CHECK (study_goal IS NULL OR study_goal IN ('ace_exams', 'master_skill', 'daily_habit'));

ALTER TABLE public.profiles
  DROP CONSTRAINT IF EXISTS profiles_study_subjects_check,
  ADD CONSTRAINT profiles_study_subjects_check
    CHECK (study_subjects IS NULL OR cardinality(study_subjects) <= 20);

-- ── Events ───────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.funnel_events (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  device_id   uuid        NOT NULL,
  user_id     uuid        REFERENCES auth.users(id) ON DELETE SET NULL,
  event       text        NOT NULL,
  props       jsonb       NOT NULL DEFAULT '{}'::jsonb,
  platform    text,
  created_at  timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT funnel_events_event_check CHECK (event IN (
    'onboarding_started',
    'goal_selected',
    'subjects_selected',
    'signup_submitted',
    'account_ready',
    'first_run_viewed',
    'first_run_choice',
    'first_quiz_generated',
    'quiz_completed',
    'push_prompt_shown',
    'push_prompt_answered'
  )),
  CONSTRAINT funnel_events_props_size CHECK (pg_column_size(props) <= 2048),
  CONSTRAINT funnel_events_platform_check
    CHECK (platform IS NULL OR platform IN ('web', 'android', 'ios', 'other'))
);

CREATE INDEX IF NOT EXISTS funnel_events_device_idx
  ON public.funnel_events (device_id, event);
CREATE INDEX IF NOT EXISTS funnel_events_started_idx
  ON public.funnel_events (created_at)
  WHERE event = 'onboarding_started';

ALTER TABLE public.funnel_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Anyone can record their own funnel events" ON public.funnel_events;
CREATE POLICY "Anyone can record their own funnel events"
  ON public.funnel_events
  FOR INSERT
  TO anon, authenticated
  WITH CHECK (user_id IS NULL OR user_id = auth.uid());

REVOKE ALL ON public.funnel_events FROM anon, authenticated;
GRANT INSERT ON public.funnel_events TO anon, authenticated;

-- ── Read side (admin) ────────────────────────────────────────────────────────
-- Cohort = installs whose onboarding STARTED in the window, so every step is a
-- share of the same people. Steps are counted per device, not per event, so a
-- user who backs out and re-enters a screen isn't counted twice.
CREATE OR REPLACE FUNCTION public.admin_activation_funnel(p_days int DEFAULT 30)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH cohort AS (
    SELECT DISTINCT device_id
    FROM funnel_events
    WHERE event = 'onboarding_started'
      AND created_at >= now() - make_interval(days => p_days)
  ),
  reached AS (
    SELECT e.event, count(DISTINCT e.device_id) AS devices
    FROM funnel_events e
    JOIN cohort c USING (device_id)
    GROUP BY e.event
  ),
  choices AS (
    SELECT coalesce(e.props->>'choice', 'unknown') AS choice,
           count(DISTINCT e.device_id) AS devices
    FROM funnel_events e
    JOIN cohort c USING (device_id)
    WHERE e.event = 'first_run_choice'
    GROUP BY 1
  ),
  push_answers AS (
    SELECT coalesce(e.props->>'result', 'unknown') AS result,
           count(DISTINCT e.device_id) AS devices
    FROM funnel_events e
    JOIN cohort c USING (device_id)
    WHERE e.event = 'push_prompt_answered'
    GROUP BY 1
  ),
  signups AS (
    SELECT id, xp, streak
    FROM profiles
    WHERE created_at >= now() - make_interval(days => p_days)
  )
  SELECT jsonb_build_object(
    'days',              p_days,
    'steps',             coalesce((SELECT jsonb_object_agg(event, devices) FROM reached), '{}'::jsonb),
    'first_run_choices', coalesce((SELECT jsonb_object_agg(choice, devices) FROM choices), '{}'::jsonb),
    'push_answers',      coalesce((SELECT jsonb_object_agg(result, devices) FROM push_answers), '{}'::jsonb),
    'signups',           (SELECT count(*) FROM signups),
    'activated',         (SELECT count(*) FROM signups WHERE xp > 0),
    'with_streak',       (SELECT count(*) FROM signups WHERE streak > 0),
    'with_push_token',   (SELECT count(DISTINCT t.user_id)
                            FROM device_tokens t
                            JOIN signups s ON s.id = t.user_id)
  );
$$;

REVOKE ALL ON FUNCTION public.admin_activation_funnel(int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_activation_funnel(int) TO service_role;
