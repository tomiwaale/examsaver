-- ============================================================
-- Migration 028: log_activity RPC
--
-- A single SECURITY DEFINER function that any authenticated
-- caller (backend service role or Flutter RPC) can use to
-- append a row to activity_feed without needing an INSERT
-- RLS policy on that table.
-- ============================================================

CREATE OR REPLACE FUNCTION public.log_activity(
  p_user_id UUID,
  p_type     TEXT,
  p_metadata JSONB DEFAULT '{}'
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  INSERT INTO public.activity_feed (user_id, type, metadata)
  VALUES (p_user_id, p_type, p_metadata);
$$;
