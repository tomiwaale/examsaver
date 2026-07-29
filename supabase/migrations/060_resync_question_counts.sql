-- ============================================================================
-- Migration 060: Resync study_sets.question_count with items
--
-- Between the 057 push and the backend deploy, the old backend's upsert kept
-- rewriting `items` without touching `question_count` — so a set regenerated
-- in that window can claim 20 questions while holding 10. That stale count is
-- what the room-setup screen locks to for pinned challenges.
--
-- One-off repair; the deployed backend keeps the two in sync from here on,
-- and per-generation quiz rows always insert with an accurate count.
-- ============================================================================

UPDATE public.study_sets
   SET question_count = jsonb_array_length(items)
 WHERE jsonb_typeof(items) = 'array'
   AND question_count IS DISTINCT FROM jsonb_array_length(items);
