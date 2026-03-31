-- ============================================================
-- Migration 017: Relax shared_sets RLS to one-way follow
-- ============================================================
-- Previously required mutual follows. Now sender just needs to
-- follow the recipient (one-way is enough to share/challenge).
-- ============================================================

DROP POLICY IF EXISTS "Users can share to mutual followers" ON public.shared_sets;

CREATE POLICY "Users can share to followers"
  ON public.shared_sets FOR INSERT
  WITH CHECK (
    auth.uid() = sender_id
    AND EXISTS (
      SELECT 1 FROM public.follows
      WHERE follower_id = sender_id AND following_id = recipient_id
    )
  );
