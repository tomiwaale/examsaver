-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 110: Development fixtures
-- ─────────────────────────────────────────────────────────────────────────────
--
-- A published case needs a doctor's sign-off, and that gate is the point of the
-- whole feature. But the app cannot be built against an empty library, and the
-- first real sign-off is days away.
--
-- The tempting fix is a debug flag in the client that shows drafts. That is
-- exactly wrong: it puts a code path in the shipped app that can render
-- unreviewed medical content, and the only thing standing between a student and
-- that path is a build flag.
--
-- So instead: a fixture is a real published case that students CANNOT SEE. It
-- is excluded from clinical_case_cards, which is the only thing the catalogue
-- endpoint reads, so invisibility is a property of the data rather than of a
-- conditional somewhere. A fixture may publish without a reviewer precisely
-- BECAUSE nobody can reach it; the sign-off requirement is untouched for
-- everything students can actually see.
--
-- Depends on: 107 (clinical_cases, the publish gate, clinical_case_cards).
-- ─────────────────────────────────────────────────────────────────────────────

ALTER TABLE public.clinical_cases
  ADD COLUMN IF NOT EXISTS dev_fixture BOOLEAN NOT NULL DEFAULT FALSE;

COMMENT ON COLUMN public.clinical_cases.dev_fixture IS
  'Published but hidden from students. For building against; never teaching material.';


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. THE SIGN-OFF CONSTRAINT, NARROWED TO WHAT STUDENTS CAN SEE
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.clinical_cases
  DROP CONSTRAINT IF EXISTS clinical_cases_published_is_reviewed;

ALTER TABLE public.clinical_cases
  ADD CONSTRAINT clinical_cases_published_is_reviewed CHECK (
    status <> 'published'
    OR dev_fixture
    OR (reviewed_by IS NOT NULL
        AND reviewed_at IS NOT NULL
        AND live_revision_id IS NOT NULL)
  );


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. THE CATALOGUE STOPS AT FIXTURES
-- ═══════════════════════════════════════════════════════════════════════════
--
-- This is the load-bearing line in the migration. The list endpoint reads only
-- this view, so a fixture is unreachable by construction rather than by a
-- filter someone has to remember to write.

CREATE OR REPLACE VIEW public.clinical_case_cards AS
SELECT
  c.id, c.slug, c.title, c.department, c.exam_target, c.difficulty,
  c.live_revision_id, c.published_at,
  r.cue_count,
  COALESCE(jsonb_array_length(r.blueprint -> 'scoring' -> 'items'), 0) AS rubric_items
FROM public.clinical_cases c
LEFT JOIN public.clinical_case_revisions r ON r.id = c.live_revision_id
WHERE c.status = 'published'
  AND NOT c.dev_fixture;

GRANT SELECT ON public.clinical_case_cards TO authenticated, service_role;

COMMENT ON VIEW public.clinical_case_cards IS
  'Published, reviewed cases for the picker. Excludes blueprint (the diagnosis and the marking scheme) and dev fixtures.';


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. PUBLISHING A FIXTURE
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Same function, same validation, same dose confirmation. The ONLY thing a
-- fixture skips is the reviewer, and only because no student can reach it.

CREATE OR REPLACE FUNCTION public.publish_clinical_case(
  p_case_id      UUID,
  p_published_by UUID,
  p_keyterms     JSONB DEFAULT '[]'::jsonb,
  p_cue_count    INTEGER DEFAULT 0
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_case        public.clinical_cases;
  v_revision    INTEGER;
  v_revision_id UUID;
  v_dose_count  INTEGER;
BEGIN
  SELECT * INTO v_case FROM public.clinical_cases WHERE id = p_case_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No such clinical case: %', p_case_id;
  END IF;

  IF COALESCE(v_case.validation ->> 'ok', 'false') <> 'true' THEN
    RAISE EXCEPTION 'Case % has not passed validation.', v_case.slug
      USING HINT = 'Run the validator and clear every error first.';
  END IF;

  -- A fixture is invisible to students, so it may publish unreviewed. Anything
  -- a student can reach still needs a doctor's name against it.
  IF NOT v_case.dev_fixture
     AND (v_case.reviewed_by IS NULL OR v_case.reviewed_at IS NULL) THEN
    RAISE EXCEPTION 'Case % has no clinical sign-off.', v_case.slug
      USING HINT = 'A doctor must review and sign the case before it can publish.';
  END IF;

  -- Dose confirmation is NOT waived for fixtures. A wrong dose in a fixture
  -- still ends up in a screenshot, a demo, or a developer's head.
  SELECT COUNT(*) INTO v_dose_count
  FROM jsonb_array_elements_text(COALESCE(v_case.validation -> 'doses', '[]'::jsonb)) d
  WHERE NOT (v_case.doses_confirmed ? d);

  IF v_dose_count > 0 THEN
    RAISE EXCEPTION '% drug dose(s) in case % have not been confirmed by the reviewer.',
      v_dose_count, v_case.slug
      USING HINT = 'Tick every dose in the review sheet before publishing.';
  END IF;

  IF jsonb_typeof(v_case.blueprint -> 'scoring' -> 'items') <> 'array'
     OR jsonb_array_length(v_case.blueprint -> 'scoring' -> 'items') = 0 THEN
    RAISE EXCEPTION 'Case % has an empty rubric; there would be nothing to score.',
      v_case.slug;
  END IF;

  SELECT COALESCE(MAX(revision), 0) + 1 INTO v_revision
  FROM public.clinical_case_revisions WHERE case_id = p_case_id;

  INSERT INTO public.clinical_case_revisions (
    case_id, revision, blueprint,
    reviewed_by, reviewed_at, reviewer_credentials,
    validator_version, blueprint_version,
    keyterms, cue_count, published_by
  ) VALUES (
    p_case_id, v_revision, v_case.blueprint,
    v_case.reviewed_by, v_case.reviewed_at, v_case.reviewer_credentials,
    (v_case.validation ->> 'validator_version')::INTEGER,
    (v_case.validation ->> 'blueprint_version')::INTEGER,
    COALESCE(p_keyterms, '[]'::jsonb), COALESCE(p_cue_count, 0), p_published_by
  )
  RETURNING id INTO v_revision_id;

  UPDATE public.clinical_cases
     SET status = 'published', live_revision_id = v_revision_id, published_at = NOW()
   WHERE id = p_case_id;

  RETURN v_revision_id;
END;
$$;

REVOKE ALL ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) FROM anon;
REVOKE ALL ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) TO service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. WHO CAN SEE A FIXTURE
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Admins, through the API's own check. The RLS policy from 107 already allows
-- a published case to be selected directly, so this narrows it: a fixture row
-- is admin-only however it is reached.

DROP POLICY IF EXISTS "clinical_cases_select_published" ON public.clinical_cases;
CREATE POLICY "clinical_cases_select_published" ON public.clinical_cases
  FOR SELECT USING (
    (status = 'published' AND NOT dev_fixture)
    OR public.is_admin()
  );
