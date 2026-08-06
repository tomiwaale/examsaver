-- ============================================================================
-- Migration 061: Scope room question draws to the exact source material
--
-- draw_bank_questions matched only on `subject` (a broad category like
-- "biology") or `topic`, never on which material was actually picked. Any
-- material-backed room could therefore be filled with questions banked from
-- a completely different document — including another user's — as long as
-- it shared the subject tag. Worse, `p_exclude_user` then filtered OUT the
-- host's own material's questions specifically, so once the bank held enough
-- same-subject content from other users, a room almost never contained
-- questions from the document the host actually selected.
--
-- p_material_id makes the draw exact: when supplied, only rows banked from
-- that literal material qualify — no cross-document, no cross-user mixing,
-- and no exclusion (every row under that material_id is by definition
-- faithful to the document, even if the host has seen it before). Topic/
-- subject pooling is kept for topic-only rooms with no source document,
-- where drawing from everyone's contributions is the intended behaviour.
-- ============================================================================

DROP FUNCTION IF EXISTS public.draw_bank_questions(INTEGER, TEXT, TEXT, TEXT, UUID);

CREATE FUNCTION public.draw_bank_questions(
  p_count        INTEGER,
  p_topic        TEXT DEFAULT NULL,
  p_subject      TEXT DEFAULT NULL,
  p_difficulty   TEXT DEFAULT NULL,
  p_exclude_user UUID DEFAULT NULL,
  p_material_id  UUID DEFAULT NULL
)
RETURNS TABLE (
  id            UUID,
  question      TEXT,
  options       JSONB,
  correct_index INTEGER,
  explanation   TEXT,
  topic         TEXT
)
LANGUAGE plpgsql
AS $$
#variable_conflict use_column
DECLARE
  v_count INTEGER := LEAST(GREATEST(COALESCE(p_count, 10), 1), 100);
BEGIN
  RETURN QUERY
  WITH picked AS (
    SELECT q.id
    FROM public.question_bank q
    WHERE q.is_shared
      AND (p_difficulty IS NULL OR q.difficulty = p_difficulty)
      AND (
        CASE
          WHEN p_material_id IS NOT NULL THEN
            -- Material-backed draw: exact document match only.
            q.source_material_id = p_material_id
          ELSE
            -- Topic-only draw: no document to be faithful to, so pooled
            -- matching across users is intended.
            (p_exclude_user IS NULL OR q.source_user_id IS DISTINCT FROM p_exclude_user)
            AND (
              (p_topic IS NULL AND p_subject IS NULL)
              OR (p_topic   IS NOT NULL AND lower(q.topic) = lower(p_topic))
              OR (p_subject IS NOT NULL AND q.subject     = lower(p_subject))
            )
        END
      )
    ORDER BY q.times_served ASC, random()
    LIMIT v_count
  ), bumped AS (
    UPDATE public.question_bank q
    SET times_served = q.times_served + 1
    FROM picked
    WHERE q.id = picked.id
    RETURNING q.id, q.question, q.options, q.correct_index, q.explanation, q.topic
  )
  SELECT b.id, b.question, b.options, b.correct_index, b.explanation, b.topic
  FROM bumped b;
END;
$$;

REVOKE ALL ON FUNCTION public.draw_bank_questions(INTEGER, TEXT, TEXT, TEXT, UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.draw_bank_questions(INTEGER, TEXT, TEXT, TEXT, UUID, UUID) TO service_role;

-- ── Self-heal rooms still waiting in the lobby ───────────────────────────────
-- Question generation can run in the background while a lobby fills (see
-- _pregenerate_room_questions), so a room created just before this migration
-- may already hold subject-mixed questions from the old draw logic. Nobody
-- has started or played these rooms yet, so it's safe to clear their
-- pre-generated rows: the next /start call regenerates them with the fixed,
-- material-scoped draw. Active/completed rooms are left untouched — players
-- may already be mid-quiz or finished there.
DELETE FROM public.quiz_room_questions qrq
 USING public.quiz_rooms qr
 WHERE qrq.room_id = qr.id
   AND qr.status = 'lobby';
