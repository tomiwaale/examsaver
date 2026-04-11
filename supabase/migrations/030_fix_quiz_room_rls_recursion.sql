-- ============================================================
-- Migration 030: Fix quiz room RLS recursion
--
-- Root cause:
-- - quiz_rooms SELECT policy queried quiz_room_players
-- - quiz_room_players SELECT policy queried quiz_rooms
-- This caused Postgres to recurse while evaluating invite and room queries.
--
-- Fix:
-- - move room/host/player/invite checks into SECURITY DEFINER helpers
-- - rebuild the room-related SELECT/INSERT policies to use those helpers
-- ============================================================

CREATE OR REPLACE FUNCTION public.is_quiz_room_host(
  p_room_id UUID,
  p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    p_user_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.quiz_rooms
      WHERE id = p_room_id
        AND host_id = p_user_id
    ),
    FALSE
  );
$$;

CREATE OR REPLACE FUNCTION public.is_quiz_room_player(
  p_room_id UUID,
  p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    p_user_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.quiz_room_players
      WHERE room_id = p_room_id
        AND user_id = p_user_id
    ),
    FALSE
  );
$$;

CREATE OR REPLACE FUNCTION public.has_pending_quiz_room_invite(
  p_room_id UUID,
  p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    p_user_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.quiz_room_invites
      WHERE room_id = p_room_id
        AND invitee_id = p_user_id
        AND status = 'pending'
    ),
    FALSE
  );
$$;

CREATE OR REPLACE FUNCTION public.can_view_quiz_room(
  p_room_id UUID,
  p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    public.is_quiz_room_host(p_room_id, p_user_id)
    OR public.is_quiz_room_player(p_room_id, p_user_id)
    OR public.has_pending_quiz_room_invite(p_room_id, p_user_id);
$$;

CREATE OR REPLACE FUNCTION public.can_participate_in_quiz_room(
  p_room_id UUID,
  p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    public.is_quiz_room_host(p_room_id, p_user_id)
    OR public.is_quiz_room_player(p_room_id, p_user_id);
$$;

CREATE OR REPLACE FUNCTION public.is_quiz_room_live_or_completed(
  p_room_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.quiz_rooms
    WHERE id = p_room_id
      AND status IN ('active', 'completed')
  );
$$;

CREATE OR REPLACE FUNCTION public.is_quiz_room_player_owner(
  p_player_id UUID,
  p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    p_user_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.quiz_room_players
      WHERE id = p_player_id
        AND user_id = p_user_id
    ),
    FALSE
  );
$$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Players can view their room" ON public.quiz_rooms;
  DROP POLICY IF EXISTS "Invitees can view invited rooms" ON public.quiz_rooms;

  DROP POLICY IF EXISTS "Players can view all players in room"
    ON public.quiz_room_players;

  DROP POLICY IF EXISTS "Players can view questions"
    ON public.quiz_room_questions;

  DROP POLICY IF EXISTS "Players can submit answers"
    ON public.quiz_room_answers;
  DROP POLICY IF EXISTS "Players can view answers"
    ON public.quiz_room_answers;
END $$;

CREATE POLICY "Room viewers can read room"
  ON public.quiz_rooms FOR SELECT
  USING (public.can_view_quiz_room(id, auth.uid()));

CREATE POLICY "Players can view all players in room"
  ON public.quiz_room_players FOR SELECT
  USING (public.can_participate_in_quiz_room(room_id, auth.uid()));

CREATE POLICY "Players can view questions"
  ON public.quiz_room_questions FOR SELECT
  USING (
    public.can_participate_in_quiz_room(room_id, auth.uid())
    AND public.is_quiz_room_live_or_completed(room_id)
  );

CREATE POLICY "Players can submit answers"
  ON public.quiz_room_answers FOR INSERT
  WITH CHECK (public.is_quiz_room_player_owner(player_id, auth.uid()));

CREATE POLICY "Players can view answers"
  ON public.quiz_room_answers FOR SELECT
  USING (public.can_participate_in_quiz_room(room_id, auth.uid()));
