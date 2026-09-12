-- ============================================================
-- Migration 099: Idempotency for offline replay
-- ============================================================
-- Premium users study offline. Every review or quiz result taken without a
-- connection is queued on the device and replayed when one returns, which
-- creates a failure the online-only app never had: a request the server
-- processed but whose response the client never saw. The device cannot tell
-- that apart from a request that never arrived, so it retries — and the user
-- is credited the XP, the streak day and the review event a second time.
--
-- So each queued mutation carries a client-generated id, and this table is the
-- record of which ones have already been applied. The endpoints claim the id
-- before doing any work; a claim that conflicts means the write already
-- happened and the call returns without repeating it.
--
-- Rows are disposable. They exist only to cover the window between a device
-- queueing work and that work landing, which is days at the outside — see the
-- purge at the bottom.
-- ============================================================

CREATE TABLE IF NOT EXISTS public.sync_mutations (
  user_id            UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  -- Generated on the device (uuid v4). Not a PK on its own: scoping by user
  -- means one account can never block another's replay, however the id was
  -- produced.
  client_mutation_id TEXT NOT NULL,
  -- 'flashcard_review' | 'quiz_results'. Recorded for debugging a stuck queue.
  kind               TEXT NOT NULL,
  applied_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, client_mutation_id)
);

-- Supports the purge below, which is the only query that does not go through
-- the primary key.
CREATE INDEX IF NOT EXISTS idx_sync_mutations_applied
  ON public.sync_mutations (applied_at);

ALTER TABLE public.sync_mutations ENABLE ROW LEVEL SECURITY;

-- Users may read their own rows — useful for support ("did my offline session
-- ever land?") and harmless. No INSERT, UPDATE or DELETE policy: only the API
-- writes here, with the service role, and a client that could forge or remove
-- a row could replay a mutation twice or block one entirely.
DROP POLICY IF EXISTS "sync_mutations_select_own" ON public.sync_mutations;
CREATE POLICY "sync_mutations_select_own" ON public.sync_mutations
  FOR SELECT USING (auth.uid() = user_id);

-- ============================================================
-- Purge
-- ============================================================
-- The outbox gives up on an entry after ~12 attempts, and a device that has
-- been offline for a month has bigger problems than a duplicate review, so a
-- 30-day window is comfortably longer than any replay can survive.
CREATE OR REPLACE FUNCTION public.purge_sync_mutations()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  deleted INTEGER;
BEGIN
  DELETE FROM public.sync_mutations
  WHERE applied_at < NOW() - INTERVAL '30 days';
  GET DIAGNOSTICS deleted = ROW_COUNT;
  RETURN deleted;
END;
$$;

COMMENT ON FUNCTION public.purge_sync_mutations() IS
  'Drops offline-replay idempotency keys older than 30 days. Safe to run daily.';
