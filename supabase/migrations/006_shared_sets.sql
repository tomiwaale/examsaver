-- ============================================================
-- Migration 006: Shared study sets between mutual followers
-- ============================================================

CREATE TABLE IF NOT EXISTS public.shared_sets (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_id     UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  recipient_id  UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  study_set_id  UUID NOT NULL REFERENCES public.study_sets(id) ON DELETE CASCADE,
  set_type      TEXT NOT NULL CHECK (set_type IN ('mcq', 'flashcard', 'fill_blank', 'summary')),
  material_title TEXT NOT NULL,
  message       TEXT,
  read_at       TIMESTAMPTZ,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (sender_id <> recipient_id)
);

-- Index for inbox queries
CREATE INDEX IF NOT EXISTS idx_shared_sets_recipient ON public.shared_sets (recipient_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_shared_sets_sender    ON public.shared_sets (sender_id, created_at DESC);

-- RLS
ALTER TABLE public.shared_sets ENABLE ROW LEVEL SECURITY;

-- Sender can insert (only to mutual followers — enforced in app + check below)
CREATE POLICY "Users can share to mutual followers"
  ON public.shared_sets FOR INSERT
  WITH CHECK (
    auth.uid() = sender_id
    AND EXISTS (
      -- recipient follows sender
      SELECT 1 FROM public.follows
      WHERE follower_id = recipient_id AND following_id = sender_id
    )
    AND EXISTS (
      -- sender follows recipient
      SELECT 1 FROM public.follows
      WHERE follower_id = sender_id AND following_id = recipient_id
    )
  );

-- Both parties can read
CREATE POLICY "Participants can read shared sets"
  ON public.shared_sets FOR SELECT
  USING (auth.uid() = sender_id OR auth.uid() = recipient_id);

-- Recipient can mark as read
CREATE POLICY "Recipient can update read_at"
  ON public.shared_sets FOR UPDATE
  USING (auth.uid() = recipient_id)
  WITH CHECK (auth.uid() = recipient_id);

-- Sender can delete (recall a share)
CREATE POLICY "Sender can delete shared sets"
  ON public.shared_sets FOR DELETE
  USING (auth.uid() = sender_id);
