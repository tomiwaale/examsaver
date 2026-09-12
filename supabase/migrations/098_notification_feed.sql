-- ============================================================
-- Migration 098: In-app notification feed
-- ============================================================
-- Admin messages (and any future system message) were push-only: the
-- admin-push-notification edge function fired FCM and stored nothing. A user
-- who had push disabled, or who cleared the notification shade, had no way to
-- ever see the message again, and the in-app bell had no row to render.
--
-- Everything else the bell shows — challenge invites, room invites, followers,
-- shared sets, DMs — is already queryable from its own table. This table is
-- only for messages that have no other home in the app.
-- ============================================================

CREATE TABLE IF NOT EXISTS public.notifications (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  -- 'admin' today. Kept open so lifecycle/system messages can land here later
  -- without another migration.
  kind        TEXT NOT NULL DEFAULT 'admin',
  title       TEXT NOT NULL,
  body        TEXT NOT NULL,
  -- In-app destination for a tap, e.g. '/practice' or '/billing'. Null means
  -- the row is informational and the tap just marks it read.
  route       TEXT,
  image_url   TEXT,
  data        JSONB,
  read_at     TIMESTAMPTZ,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- The feed query: one user's rows, newest first.
CREATE INDEX IF NOT EXISTS idx_notifications_user_created
  ON public.notifications (user_id, created_at DESC);

-- The badge query.
CREATE INDEX IF NOT EXISTS idx_notifications_unread
  ON public.notifications (user_id) WHERE read_at IS NULL;

ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

-- Read, mark read, and dismiss are all the user's own. There is deliberately
-- no INSERT policy: rows are written by the edge function with the service
-- role, so a client can never post a notification to itself or anyone else.
DROP POLICY IF EXISTS "Users can read own notifications" ON public.notifications;
CREATE POLICY "Users can read own notifications"
  ON public.notifications FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can mark own notifications read" ON public.notifications;
CREATE POLICY "Users can mark own notifications read"
  ON public.notifications FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can delete own notifications" ON public.notifications;
CREATE POLICY "Users can delete own notifications"
  ON public.notifications FOR DELETE
  USING (auth.uid() = user_id);

-- ── Mark every unread row read in one call ───────────────────────────────────
-- Opening the bell acknowledges the batch; doing it as an RPC keeps it to a
-- single round trip regardless of how many rows are waiting.
CREATE OR REPLACE FUNCTION public.mark_notifications_read()
RETURNS VOID
LANGUAGE sql SECURITY DEFINER
SET search_path = public
AS $$
  UPDATE public.notifications
     SET read_at = NOW()
   WHERE user_id = auth.uid()
     AND read_at IS NULL;
$$;

GRANT EXECUTE ON FUNCTION public.mark_notifications_read() TO authenticated;

-- Live badge updates while the app is open, the same way direct_messages and
-- follows already work.
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;
