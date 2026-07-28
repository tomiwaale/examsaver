-- ============================================================
-- Migration 055: Make ai_logs actually record generations, and
-- expose aggregate stats for the admin Generation dashboard.
--
-- Background: migration 002 pinned action_type to a fixed CHECK list
-- ('mcq','flashcard','fill_blank','summary','chat','embed'), but the
-- backend writes 'generate_mcqs', 'generate_flashcards',
-- 'generate_fill_blank', 'generate_summary' and 'challenge_topic_mcq'.
-- Every one of those inserts violated the constraint, and log_ai_call
-- swallows exceptions — so generation rows were silently dropped and
-- only 'chat' ever landed. Historical generation data is unrecoverable.
-- ============================================================

-- ── 1. Stop the constraint from silently dropping rows ───────────────────────
-- A rigid allow-list caused the data loss. Replace it with a sanity check
-- only; the backend normalises action_type to a canonical set, and a new
-- action type must never again cost us the row.
ALTER TABLE public.ai_logs
  DROP CONSTRAINT IF EXISTS ai_logs_action_type_check;

ALTER TABLE public.ai_logs
  ADD CONSTRAINT ai_logs_action_type_check
  CHECK (action_type <> '');

-- ── 2. Record how many items each call produced ──────────────────────────────
-- tokens_used measures cost; items_generated measures output. The dashboard
-- reports questions, so we need the count the model actually returned.
ALTER TABLE public.ai_logs
  ADD COLUMN IF NOT EXISTS items_generated INTEGER NOT NULL DEFAULT 0;

-- ── 3. Indexes for time-bucketed aggregation ─────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_ai_logs_created_at
  ON public.ai_logs (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_ai_logs_action_created
  ON public.ai_logs (action_type, created_at DESC);

-- ── 4. Rollup helper ─────────────────────────────────────────────────────────
-- 'question' types are MCQ + fill-in-the-blank. Flashcards and summaries are
-- reported separately so the headline number means what it says.
CREATE OR REPLACE FUNCTION public.ai_logs_question_types()
RETURNS TEXT[]
LANGUAGE sql IMMUTABLE
AS $$ SELECT ARRAY['mcq', 'fill_blank'] $$;

-- ── 5. Totals for each period ────────────────────────────────────────────────
-- Periods are calendar-aligned in UTC: "today" = since midnight UTC,
-- "week" = since Monday, "month"/"year" = since the 1st / Jan 1.
CREATE OR REPLACE FUNCTION public.generation_stats()
RETURNS TABLE (
  period      TEXT,
  questions   BIGINT,
  flashcards  BIGINT,
  summaries   BIGINT,
  calls       BIGINT,
  tokens      BIGINT,
  cost_usd    NUMERIC,
  errors      BIGINT
)
LANGUAGE sql
STABLE
AS $$
  WITH periods(period, since) AS (
    VALUES
      ('today',    date_trunc('day',   NOW() AT TIME ZONE 'UTC')),
      ('week',     date_trunc('week',  NOW() AT TIME ZONE 'UTC')),
      ('month',    date_trunc('month', NOW() AT TIME ZONE 'UTC')),
      ('year',     date_trunc('year',  NOW() AT TIME ZONE 'UTC')),
      ('all_time', TIMESTAMP '1970-01-01')
  )
  SELECT
    p.period,
    COALESCE(SUM(l.items_generated) FILTER (
      WHERE l.action_type = ANY (public.ai_logs_question_types())), 0)::BIGINT,
    COALESCE(SUM(l.items_generated) FILTER (WHERE l.action_type = 'flashcard'), 0)::BIGINT,
    COALESCE(SUM(l.items_generated) FILTER (WHERE l.action_type = 'summary'), 0)::BIGINT,
    COUNT(l.id)::BIGINT,
    COALESCE(SUM(l.tokens_used), 0)::BIGINT,
    COALESCE(SUM(l.cost_usd), 0)::NUMERIC,
    COUNT(l.id) FILTER (WHERE l.error IS NOT NULL)::BIGINT
  FROM periods p
  LEFT JOIN public.ai_logs l
    ON l.created_at >= p.since AT TIME ZONE 'UTC'
  GROUP BY p.period;
$$;

-- ── 6. Time series for the chart ─────────────────────────────────────────────
-- p_bucket: 'day' | 'week' | 'month'. p_buckets: how many to return.
-- Empty buckets are returned as zeros so the chart has no gaps.
CREATE OR REPLACE FUNCTION public.generation_timeseries(
  p_bucket  TEXT DEFAULT 'day',
  p_buckets INTEGER DEFAULT 30
)
RETURNS TABLE (
  bucket      TIMESTAMPTZ,
  questions   BIGINT,
  flashcards  BIGINT,
  summaries   BIGINT,
  calls       BIGINT,
  tokens      BIGINT,
  cost_usd    NUMERIC
)
LANGUAGE plpgsql
STABLE
AS $$
-- RETURNS TABLE names (bucket, questions, …) are plpgsql variables and would
-- otherwise collide with the identically-named CTE/result columns below.
#variable_conflict use_column
DECLARE
  v_bucket TEXT;
  v_count  INTEGER;
  v_step   INTERVAL;
BEGIN
  -- Whitelist the bucket so it can never be an injection vector
  v_bucket := CASE lower(COALESCE(p_bucket, 'day'))
                WHEN 'week'  THEN 'week'
                WHEN 'month' THEN 'month'
                ELSE 'day'
              END;
  v_count := LEAST(GREATEST(COALESCE(p_buckets, 30), 1), 365);
  v_step  := ('1 ' || v_bucket)::INTERVAL;

  RETURN QUERY
  WITH series AS (
    SELECT generate_series(
      date_trunc(v_bucket, NOW()) - ((v_count - 1) * v_step),
      date_trunc(v_bucket, NOW()),
      v_step
    ) AS bucket
  )
  SELECT
    s.bucket,
    COALESCE(SUM(l.items_generated) FILTER (
      WHERE l.action_type = ANY (public.ai_logs_question_types())), 0)::BIGINT,
    COALESCE(SUM(l.items_generated) FILTER (WHERE l.action_type = 'flashcard'), 0)::BIGINT,
    COALESCE(SUM(l.items_generated) FILTER (WHERE l.action_type = 'summary'), 0)::BIGINT,
    COUNT(l.id)::BIGINT,
    COALESCE(SUM(l.tokens_used), 0)::BIGINT,
    COALESCE(SUM(l.cost_usd), 0)::NUMERIC
  FROM series s
  LEFT JOIN public.ai_logs l
    ON date_trunc(v_bucket, l.created_at) = s.bucket
  GROUP BY s.bucket
  ORDER BY s.bucket;
END;
$$;

-- ── 7. Per-type breakdown over an arbitrary window ───────────────────────────
CREATE OR REPLACE FUNCTION public.generation_breakdown(p_days INTEGER DEFAULT 30)
RETURNS TABLE (
  action_type TEXT,
  items       BIGINT,
  calls       BIGINT,
  tokens      BIGINT,
  cost_usd    NUMERIC,
  avg_ms      INTEGER
)
LANGUAGE sql
STABLE
AS $$
  SELECT
    l.action_type,
    COALESCE(SUM(l.items_generated), 0)::BIGINT,
    COUNT(*)::BIGINT,
    COALESCE(SUM(l.tokens_used), 0)::BIGINT,
    COALESCE(SUM(l.cost_usd), 0)::NUMERIC,
    COALESCE(AVG(l.duration_ms), 0)::INTEGER
  FROM public.ai_logs l
  WHERE l.created_at >= NOW() - (LEAST(GREATEST(COALESCE(p_days, 30), 1), 3650) || ' days')::INTERVAL
  GROUP BY l.action_type
  ORDER BY 2 DESC;
$$;

-- ── 8. Permissions ───────────────────────────────────────────────────────────
-- ai_logs is admin-read-only under RLS. These are STABLE/invoker functions, so
-- the caller's RLS still applies; the admin portal reads them with the service
-- role. Revoke from anon so they are never reachable from a public key.
REVOKE ALL ON FUNCTION public.generation_stats()                      FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.generation_timeseries(TEXT, INTEGER)    FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.generation_breakdown(INTEGER)           FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.generation_stats()                   TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.generation_timeseries(TEXT, INTEGER) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.generation_breakdown(INTEGER)        TO authenticated, service_role;
