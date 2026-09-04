-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 086 — User feedback
--
-- In-app feedback: the user picks a category ("find any bugs or errors?",
-- "something i wish ExamSaver could do is…") and writes a message. Admins
-- triage the result from the dashboard.
--
-- Two decisions worth recording:
--
--   1. user_id is ON DELETE SET NULL and the submitter's email / display name
--      are snapshotted onto the row. Feedback outlives the account that sent
--      it — a bug report is still a bug report after the reporter deletes
--      their account, and "who said this" must survive that.
--
--   2. Inserts go through submit_feedback() rather than a plain INSERT policy.
--      The RPC owns the rate limit, the length validation and the identity
--      snapshot, so none of the three can be skipped by a client talking to
--      PostgREST directly.
--
-- Depends on: 001 (profiles), 005 (public.is_admin), 080 (is_service_context).
-- ─────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. Table
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.feedback (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  -- Who sent it. NULL once the account is deleted; the snapshot columns below
  -- keep the row meaningful after that.
  user_id           UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  user_email        TEXT,
  user_display_name TEXT,

  -- What kind of feedback. Mirrors the five cards on the feedback screen.
  category          TEXT NOT NULL
                      CHECK (category IN ('bug', 'annoying', 'love', 'wish', 'general')),
  message           TEXT NOT NULL
                      CHECK (char_length(btrim(message)) BETWEEN 1 AND 4000),

  -- Optional reply-to, for a user who wants an answer at a different address.
  contact_email     TEXT,

  -- Context captured automatically so a bug report is actionable without a
  -- follow-up round trip.
  app_version       TEXT,
  platform          TEXT,
  screen            TEXT,
  plan_at_submit    TEXT,

  -- Triage
  status            TEXT NOT NULL DEFAULT 'new'
                      CHECK (status IN ('new', 'in_progress', 'resolved', 'wont_fix')),
  -- USER-VISIBLE. The app renders this back to the submitter under "From the
  -- team" on their feedback history, and the RLS SELECT policy below lets them
  -- read the whole row. This is a reply, not a private triage note — do not
  -- put anything here you would not send to the user.
  admin_note        TEXT,
  handled_by        UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  handled_at        TIMESTAMPTZ,

  metadata          JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- The dashboard's default view is "newest first, optionally filtered by status
-- or category", so those are the three indexes that matter.
CREATE INDEX IF NOT EXISTS feedback_created_at_idx ON public.feedback (created_at DESC);
CREATE INDEX IF NOT EXISTS feedback_status_idx     ON public.feedback (status, created_at DESC);
CREATE INDEX IF NOT EXISTS feedback_category_idx   ON public.feedback (category, created_at DESC);
CREATE INDEX IF NOT EXISTS feedback_user_id_idx    ON public.feedback (user_id);

-- ═══════════════════════════════════════════════════════════════════════════
-- 2. updated_at
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.touch_feedback_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS feedback_set_updated_at ON public.feedback;
CREATE TRIGGER feedback_set_updated_at
  BEFORE UPDATE ON public.feedback
  FOR EACH ROW EXECUTE FUNCTION public.touch_feedback_updated_at();

-- ═══════════════════════════════════════════════════════════════════════════
-- 3. RLS
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.feedback ENABLE ROW LEVEL SECURITY;

-- Users read back what they sent (so the app can show "your feedback" and a
-- reply, later). No INSERT policy: submissions go through submit_feedback().
DROP POLICY IF EXISTS "Users can read own feedback" ON public.feedback;
CREATE POLICY "Users can read own feedback"
  ON public.feedback FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Admins can read all feedback" ON public.feedback;
CREATE POLICY "Admins can read all feedback"
  ON public.feedback FOR SELECT
  USING (public.is_admin());

DROP POLICY IF EXISTS "Admins can update feedback" ON public.feedback;
CREATE POLICY "Admins can update feedback"
  ON public.feedback FOR UPDATE
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins can delete feedback" ON public.feedback;
CREATE POLICY "Admins can delete feedback"
  ON public.feedback FOR DELETE
  USING (public.is_admin());

-- ═══════════════════════════════════════════════════════════════════════════
-- 4. submit_feedback — the only way in
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Validates, rate-limits, snapshots the submitter's identity, inserts.
-- User-facing failures use SQLSTATE X0001, which the Flutter client surfaces
-- verbatim (see core/utils/error_messages.dart).

CREATE OR REPLACE FUNCTION public.submit_feedback(
  p_category      TEXT,
  p_message       TEXT,
  p_contact_email TEXT DEFAULT NULL,
  p_app_version   TEXT DEFAULT NULL,
  p_platform      TEXT DEFAULT NULL,
  p_screen        TEXT DEFAULT NULL,
  p_metadata      JSONB DEFAULT '{}'::jsonb
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id      UUID := auth.uid();
  v_message      TEXT := btrim(COALESCE(p_message, ''));
  v_email        TEXT;
  v_display_name TEXT;
  v_plan         TEXT;
  v_recent       INTEGER;
  v_id           UUID;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'You must be signed in to send feedback.' USING ERRCODE = 'X0001';
  END IF;

  IF p_category IS NULL
     OR p_category NOT IN ('bug', 'annoying', 'love', 'wish', 'general') THEN
    RAISE EXCEPTION 'Please pick what your feedback is about.' USING ERRCODE = 'X0001';
  END IF;

  IF v_message = '' THEN
    RAISE EXCEPTION 'Please write your feedback before sending.' USING ERRCODE = 'X0001';
  END IF;

  IF char_length(v_message) > 4000 THEN
    RAISE EXCEPTION 'That is a bit long — please keep it under 4000 characters.'
      USING ERRCODE = 'X0001';
  END IF;

  -- Rate limit: 10 submissions per rolling 24 hours. Generous for a real user,
  -- tight enough that a stuck retry loop cannot flood the table.
  SELECT COUNT(*) INTO v_recent
    FROM public.feedback
   WHERE user_id = v_user_id
     AND created_at > NOW() - INTERVAL '24 hours';

  IF v_recent >= 10 THEN
    RAISE EXCEPTION 'You have sent a lot of feedback today — please try again tomorrow.'
      USING ERRCODE = 'X0001';
  END IF;

  -- Exact-duplicate guard: the same message in the same category within a
  -- minute is a double-tap, not a second opinion.
  IF EXISTS (
    SELECT 1 FROM public.feedback
     WHERE user_id = v_user_id
       AND category = p_category
       AND btrim(message) = v_message
       AND created_at > NOW() - INTERVAL '1 minute'
  ) THEN
    RAISE EXCEPTION 'We already got that one — thank you!' USING ERRCODE = 'X0001';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id = v_user_id;
  SELECT display_name, plan INTO v_display_name, v_plan
    FROM public.profiles WHERE id = v_user_id;

  INSERT INTO public.feedback (
    user_id, user_email, user_display_name,
    category, message, contact_email,
    app_version, platform, screen, plan_at_submit, metadata
  ) VALUES (
    v_user_id, v_email, v_display_name,
    p_category, v_message, NULLIF(btrim(COALESCE(p_contact_email, '')), ''),
    NULLIF(btrim(COALESCE(p_app_version, '')), ''),
    NULLIF(btrim(COALESCE(p_platform, '')), ''),
    NULLIF(btrim(COALESCE(p_screen, '')), ''),
    v_plan,
    COALESCE(p_metadata, '{}'::jsonb)
  )
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_feedback(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_feedback(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 5. admin_feedback_stats — the dashboard header
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.admin_feedback_stats()
RETURNS TABLE (
  total        BIGINT,
  new_count    BIGINT,
  in_progress  BIGINT,
  resolved     BIGINT,
  wont_fix     BIGINT,
  last_7_days  BIGINT,
  bugs_open    BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- SECURITY DEFINER reads every row, so the caller has to earn it. The admin
  -- dashboard reaches this two ways: a signed-in admin session (is_admin), and
  -- the service-role key from a server component, where auth.uid() is NULL.
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  RETURN QUERY
  SELECT
    COUNT(*)                                                       AS total,
    COUNT(*) FILTER (WHERE f.status = 'new')                       AS new_count,
    COUNT(*) FILTER (WHERE f.status = 'in_progress')               AS in_progress,
    COUNT(*) FILTER (WHERE f.status = 'resolved')                  AS resolved,
    COUNT(*) FILTER (WHERE f.status = 'wont_fix')                  AS wont_fix,
    COUNT(*) FILTER (WHERE f.created_at > NOW() - INTERVAL '7 days') AS last_7_days,
    COUNT(*) FILTER (WHERE f.category = 'bug'
                       AND f.status IN ('new', 'in_progress'))     AS bugs_open
  FROM public.feedback f;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_feedback_stats() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_feedback_stats() TO authenticated, service_role;

GRANT SELECT ON public.feedback TO authenticated;
GRANT UPDATE, DELETE ON public.feedback TO authenticated;
