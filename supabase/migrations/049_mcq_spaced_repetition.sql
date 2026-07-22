-- ============================================================
-- Migration 049: Spaced repetition for MCQ / fill-blank questions
--
-- Previously question_mastery only tracked a one-way "mastered" latch
-- (2+ consecutive correct answers -> mastered forever, never re-surfaced).
-- That's fine as a permanent, feel-good mastery badge (kept as-is, same
-- as flashcards' own `repetitions >= 2` badge, which also never reverts —
-- see get_material_mastery), but it meant MCQ/fill-blank practice had no
-- actual forgetting-curve protection: once "mastered", a question was
-- never scheduled for re-review, unlike flashcards (card_reviews).
--
-- This adds the same SM-2 scheduling fields flashcards already have
-- (ease_factor, interval_days, next_review_at) so MCQ/fill-blank answers
-- feed a real spaced-repetition schedule too. The mastery latch itself
-- is untouched — this is an additive, orthogonal signal used to power
-- due-review reminders, not a change to how "mastered" is defined.
--
-- Backend computes these via the same compute_sm2() used for
-- flashcards (single source of truth for the algorithm) — see
-- POST /api/v1/quiz/results.
-- ============================================================

ALTER TABLE question_mastery
  ADD COLUMN IF NOT EXISTS ease_factor    FLOAT NOT NULL DEFAULT 2.5,
  ADD COLUMN IF NOT EXISTS interval_days  INT   NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS next_review_at TIMESTAMPTZ;

-- NULL next_review_at means "answered before this migration, never
-- scheduled" — treated as due (same "never reviewed -> always due"
-- convention the flashcard deck already uses).
CREATE INDEX IF NOT EXISTS question_mastery_user_due_idx
  ON question_mastery (user_id, next_review_at);

-- ── Extend due-review counting to MCQ/fill-blank ─────────────────────────────
-- Redefines get_due_review_counts() (from migration 048) to also count due
-- MCQ/fill-blank questions, so send-due-review-reminders (already scheduled)
-- covers all practice types without any changes to the edge function itself.

CREATE OR REPLACE FUNCTION get_due_review_counts()
RETURNS TABLE(user_id UUID, due_count BIGINT)
LANGUAGE sql
SECURITY DEFINER
STABLE
AS $$
  WITH due_items AS (
    SELECT cr.user_id
    FROM public.card_reviews cr
    WHERE cr.next_review_at <= now()

    UNION ALL

    SELECT qm.user_id
    FROM public.question_mastery qm
    WHERE qm.next_review_at IS NULL OR qm.next_review_at <= now()
  )
  SELECT user_id, COUNT(*) AS due_count
  FROM due_items
  GROUP BY user_id;
$$;
