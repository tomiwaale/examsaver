-- ============================================================
-- Migration 090: Follow notifications + direct messages
--
-- 1. follows.seen_at so "X started following you" can be surfaced in the
--    in-app inbox (with a follow-back action) instead of only as a push.
-- 2. conversations / direct_messages: 1:1 chat between mutual followers,
--    matching the gate already used for sharing study sets.
-- ============================================================

-- ── 1. Follow notifications ──────────────────────────────────────────────────

ALTER TABLE public.follows
  ADD COLUMN IF NOT EXISTS seen_at TIMESTAMPTZ;

-- Existing follows predate this feature — mark them seen so nobody opens the
-- app to a backlog of "new follower" cards from months ago.
UPDATE public.follows
   SET seen_at = created_at
 WHERE seen_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_follows_following_created
  ON public.follows (following_id, created_at DESC);

-- The person being followed needs UPDATE to mark the notification seen; the
-- original policies only let the follower insert/delete their own rows.
DROP POLICY IF EXISTS "Followee can mark a follow seen" ON public.follows;
CREATE POLICY "Followee can mark a follow seen"
  ON public.follows FOR UPDATE
  USING (auth.uid() = following_id)
  WITH CHECK (auth.uid() = following_id);

-- Narrow that UPDATE to seen_at only. Without a column grant the policy would
-- also let someone rewrite follower_id on a row pointing at themselves — i.e.
-- forge "C follows me", which would forge a mutual follow and open a DM
-- channel to C. Column privileges are checked independently of RLS.
REVOKE UPDATE ON public.follows FROM authenticated;
GRANT UPDATE (seen_at) ON public.follows TO authenticated;

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.follows;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- ── 2. Mutual-follow helper ──────────────────────────────────────────────────

-- SECURITY DEFINER so message policies can check the pair without depending on
-- the caller's visibility of the follows table.
CREATE OR REPLACE FUNCTION public.are_mutual_followers(p_a UUID, p_b UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.follows
     WHERE follower_id = p_a AND following_id = p_b
  ) AND EXISTS (
    SELECT 1 FROM public.follows
     WHERE follower_id = p_b AND following_id = p_a
  );
$$;

-- ── 3. Conversations ─────────────────────────────────────────────────────────

-- user_a < user_b is enforced so a pair can only ever have one conversation
-- row, whichever direction it is created from.
CREATE TABLE IF NOT EXISTS public.conversations (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_a            UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  user_b            UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  last_message_at   TIMESTAMPTZ,
  last_message_text TEXT,
  last_sender_id    UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_a, user_b),
  CHECK (user_a < user_b)
);

CREATE INDEX IF NOT EXISTS idx_conversations_user_a
  ON public.conversations (user_a, last_message_at DESC);
CREATE INDEX IF NOT EXISTS idx_conversations_user_b
  ON public.conversations (user_b, last_message_at DESC);

ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Participants can view their conversations"
  ON public.conversations;
CREATE POLICY "Participants can view their conversations"
  ON public.conversations FOR SELECT
  USING (auth.uid() = user_a OR auth.uid() = user_b);

-- Rows are only ever created through get_or_create_conversation(), which
-- enforces the mutual-follow gate, so there is deliberately no INSERT policy.

-- ── 4. Messages ──────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.direct_messages (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id UUID NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  sender_id       UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  body            TEXT NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 2000),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  read_at         TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_direct_messages_conversation
  ON public.direct_messages (conversation_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_direct_messages_unread
  ON public.direct_messages (conversation_id, sender_id)
  WHERE read_at IS NULL;

ALTER TABLE public.direct_messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Participants can read messages" ON public.direct_messages;
CREATE POLICY "Participants can read messages"
  ON public.direct_messages FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
       WHERE c.id = conversation_id
         AND (auth.uid() = c.user_a OR auth.uid() = c.user_b)
    )
  );

-- Sending requires being a participant AND still mutually following the other
-- person, so unfollowing ends the ability to message.
DROP POLICY IF EXISTS "Mutual followers can send messages" ON public.direct_messages;
CREATE POLICY "Mutual followers can send messages"
  ON public.direct_messages FOR INSERT
  WITH CHECK (
    auth.uid() = sender_id
    AND EXISTS (
      SELECT 1 FROM public.conversations c
       WHERE c.id = conversation_id
         AND (auth.uid() = c.user_a OR auth.uid() = c.user_b)
         AND public.are_mutual_followers(c.user_a, c.user_b)
    )
  );

DROP POLICY IF EXISTS "Senders can delete their own messages"
  ON public.direct_messages;
CREATE POLICY "Senders can delete their own messages"
  ON public.direct_messages FOR DELETE
  USING (auth.uid() = sender_id);

-- ── 5. Keep the conversation preview in sync ─────────────────────────────────

CREATE OR REPLACE FUNCTION public.touch_conversation_on_message()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.conversations
     SET last_message_at   = NEW.created_at,
         last_message_text = LEFT(NEW.body, 200),
         last_sender_id    = NEW.sender_id
   WHERE id = NEW.conversation_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_touch_conversation ON public.direct_messages;
CREATE TRIGGER trg_touch_conversation
  AFTER INSERT ON public.direct_messages
  FOR EACH ROW EXECUTE FUNCTION public.touch_conversation_on_message();

-- ── 6. RPCs ──────────────────────────────────────────────────────────────────

-- Returns the conversation with p_other_user_id, creating it on first message.
-- Raises if the two users are not mutual followers.
CREATE OR REPLACE FUNCTION public.get_or_create_conversation(p_other_user_id UUID)
RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me    UUID := auth.uid();
  v_a     UUID;
  v_b     UUID;
  v_id    UUID;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF p_other_user_id = v_me THEN
    RAISE EXCEPTION 'Cannot start a conversation with yourself';
  END IF;
  IF NOT public.are_mutual_followers(v_me, p_other_user_id) THEN
    RAISE EXCEPTION 'You can only message people who follow you back';
  END IF;

  IF v_me < p_other_user_id THEN
    v_a := v_me; v_b := p_other_user_id;
  ELSE
    v_a := p_other_user_id; v_b := v_me;
  END IF;

  SELECT id INTO v_id
    FROM public.conversations
   WHERE user_a = v_a AND user_b = v_b;

  IF v_id IS NULL THEN
    INSERT INTO public.conversations (user_a, user_b)
         VALUES (v_a, v_b)
    ON CONFLICT (user_a, user_b) DO UPDATE SET user_a = EXCLUDED.user_a
    RETURNING id INTO v_id;
  END IF;

  RETURN v_id;
END;
$$;

-- The chat list: one row per conversation with the other participant's profile
-- and the caller's unread count, so the client doesn't need N queries.
CREATE OR REPLACE FUNCTION public.get_conversations()
RETURNS TABLE (
  id                UUID,
  other_user_id     UUID,
  display_name      TEXT,
  username          TEXT,
  avatar_url        TEXT,
  last_message_text TEXT,
  last_message_at   TIMESTAMPTZ,
  last_sender_id    UUID,
  unread_count      INTEGER
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    c.id,
    other.id,
    other.display_name,
    other.username,
    other.avatar_url,
    c.last_message_text,
    c.last_message_at,
    c.last_sender_id,
    (
      SELECT COUNT(*)::INTEGER
        FROM public.direct_messages m
       WHERE m.conversation_id = c.id
         AND m.sender_id <> auth.uid()
         AND m.read_at IS NULL
    )
  FROM public.conversations c
  JOIN public.profiles other
    ON other.id = CASE WHEN c.user_a = auth.uid() THEN c.user_b ELSE c.user_a END
 WHERE auth.uid() IN (c.user_a, c.user_b)
   AND c.last_message_at IS NOT NULL
 ORDER BY c.last_message_at DESC;
$$;

-- Marks everything the other person sent as read.
CREATE OR REPLACE FUNCTION public.mark_conversation_read(p_conversation_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.conversations c
     WHERE c.id = p_conversation_id
       AND auth.uid() IN (c.user_a, c.user_b)
  ) THEN
    RETURN;
  END IF;

  UPDATE public.direct_messages
     SET read_at = NOW()
   WHERE conversation_id = p_conversation_id
     AND sender_id <> auth.uid()
     AND read_at IS NULL;
END;
$$;

-- Total unread across every conversation — drives the header badge.
CREATE OR REPLACE FUNCTION public.unread_message_count()
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COUNT(*)::INTEGER
    FROM public.direct_messages m
    JOIN public.conversations c ON c.id = m.conversation_id
   WHERE auth.uid() IN (c.user_a, c.user_b)
     AND m.sender_id <> auth.uid()
     AND m.read_at IS NULL;
$$;

GRANT EXECUTE ON FUNCTION public.are_mutual_followers(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_or_create_conversation(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_conversations() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_conversation_read(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unread_message_count() TO authenticated;

-- ── 7. Realtime ──────────────────────────────────────────────────────────────

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.direct_messages;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
