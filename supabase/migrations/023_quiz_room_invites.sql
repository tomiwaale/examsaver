-- ============================================================
-- Migration 023: Quiz Room Invites
-- Lets hosts invite one or more existing Quizify users into a quiz room.
-- ============================================================

CREATE TABLE IF NOT EXISTS public.quiz_room_invites (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id     UUID NOT NULL REFERENCES public.quiz_rooms(id) ON DELETE CASCADE,
  inviter_id  UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  invitee_id  UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  status      TEXT NOT NULL DEFAULT 'pending'
                CHECK (status IN ('pending', 'joined', 'dismissed')),
  read_at     TIMESTAMPTZ,
  joined_at   TIMESTAMPTZ,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (room_id, invitee_id),
  CHECK (inviter_id <> invitee_id)
);

CREATE INDEX IF NOT EXISTS idx_quiz_room_invites_invitee
  ON public.quiz_room_invites(invitee_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_quiz_room_invites_room
  ON public.quiz_room_invites(room_id, created_at DESC);

ALTER TABLE public.quiz_room_invites ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Invitees can view invited rooms"
    ON public.quiz_rooms;
  DROP POLICY IF EXISTS "Invite participants can view room invites"
    ON public.quiz_room_invites;
  DROP POLICY IF EXISTS "Room host can create room invites"
    ON public.quiz_room_invites;
  DROP POLICY IF EXISTS "Invitee can update room invite"
    ON public.quiz_room_invites;
END $$;

CREATE POLICY "Invitees can view invited rooms"
  ON public.quiz_rooms FOR SELECT
  USING (
    EXISTS (
      SELECT 1
      FROM public.quiz_room_invites i
      WHERE i.room_id = id
        AND i.invitee_id = auth.uid()
        AND i.status = 'pending'
    )
  );

CREATE POLICY "Invite participants can view room invites"
  ON public.quiz_room_invites FOR SELECT
  USING (auth.uid() = inviter_id OR auth.uid() = invitee_id);

CREATE POLICY "Room host can create room invites"
  ON public.quiz_room_invites FOR INSERT
  WITH CHECK (
    auth.uid() = inviter_id
    AND EXISTS (
      SELECT 1
      FROM public.quiz_rooms r
      WHERE r.id = room_id
        AND r.host_id = auth.uid()
    )
  );

CREATE POLICY "Invitee can update room invite"
  ON public.quiz_room_invites FOR UPDATE
  USING (auth.uid() = invitee_id)
  WITH CHECK (auth.uid() = invitee_id);

DO $$ BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.quiz_room_invites;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
