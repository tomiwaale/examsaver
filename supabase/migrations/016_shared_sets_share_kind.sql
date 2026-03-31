-- ============================================================
-- Migration 016: Add share_kind column to shared_sets
-- ============================================================
-- The app sends 'share' or 'challenge' but the column was
-- missing from the original schema.
-- ============================================================

ALTER TABLE public.shared_sets
  ADD COLUMN IF NOT EXISTS share_kind TEXT NOT NULL DEFAULT 'share'
    CHECK (share_kind IN ('share', 'challenge'));
