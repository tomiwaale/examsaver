-- Prune SM-2 rows whose flashcard no longer exists.
--
-- Regenerating a deck overwrites study_sets.items in place (the row is reused
-- so card_reviews stay attached), but the generator minted a fresh uuid per
-- card, so every previous card's schedule was left pointing at an id that no
-- longer exists. Those rows can never be reviewed again, so next_review_at
-- stays in the past and they count as due forever — the home queue advertised
-- cards no session could show.
--
-- The generator now carries ids across regenerations and cleans up after
-- itself; this clears the rows that leaked before that fix.
--
-- card_review_events (the append-only history) is deliberately untouched.

DELETE FROM public.card_reviews cr
USING public.study_sets ss
WHERE ss.id = cr.study_set_id
  AND ss.type = 'flashcard'
  AND jsonb_typeof(ss.items) = 'array'
  AND jsonb_array_length(ss.items) > 0
  AND NOT EXISTS (
    SELECT 1
    FROM jsonb_array_elements(ss.items) WITH ORDINALITY AS t(item, ord)
    -- Mirrors how the client derives a card id: the item's own id, falling
    -- back to "<set_id>:<index>" for decks generated before ids existed.
    WHERE COALESCE(
            NULLIF(t.item ->> 'id', ''),
            ss.id::text || ':' || (t.ord - 1)::text
          ) = cr.card_id
  );
