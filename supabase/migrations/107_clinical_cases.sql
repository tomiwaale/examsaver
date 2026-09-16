-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 107: Clinical cases — the authored library
-- ─────────────────────────────────────────────────────────────────────────────
--
-- A clinical case is a virtual patient a student clerks by voice: bio-data,
-- history, examination, investigations, management, then presenting to a
-- consultant who grades them. The audience is medical students and doctors, so
-- a wrong lab value or a wrong dose is not a bug report, it is the end of the
-- product's credibility.
--
-- The whole design follows from one constraint: THE MODEL NEVER AUTHORS A
-- MEDICAL FACT AT RUNTIME. A case is a structured, doctor-reviewed `blueprint`
-- holding every fact the patient can state, every examination finding, every
-- investigation result and the marking scheme. The model only paraphrases it.
--
-- Why this splits into two migrations, 107 and 108:
--
--   107 (here) is the LIBRARY — authored, reviewed, published. It must be
--   deployable and fillable before any student-facing runtime exists, because
--   twenty cases have to be written and clinically signed off before the
--   feature is worth shipping. Nothing here references a session.
--
--   108 is the RUNTIME — sessions, turns, quota. It depends on this.
--
-- Why a `revisions` table rather than editing `blueprint` in place:
--
--   * A session pins the revision it started against. A case republished while
--     a student was mid-clerking must not move their mark scheme underneath
--     them — the score would be computed against rules they never saw.
--   * Published revisions are immutable, so the blueprint and every index
--     derived from it (the cue index, the ASR keyterm list, the rubric) cache
--     by revision_id and NEVER need invalidating.
--   * "Which rules applied when Dr X signed this off" stays answerable after
--     the validator has moved on without it.
--
-- Why an `audio` table: the session is conversational. Every `patient_says`
-- line, examination finding and investigation result is static reviewed text,
-- so its speech is byte-identical for every student who ever elicits it.
-- Generating it once at publish time makes the common path free and instant —
-- latency matters more than cost in a conversation, and both improve.
--
-- Depends on: 001 (profiles), 005 (public.is_admin), 080 (is_service_context).
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. THE CASE
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.clinical_cases (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  -- Stable, human-readable, and what the seed files are named for. Unique so a
  -- case cannot be imported twice under two ids.
  slug          TEXT NOT NULL UNIQUE
                  CHECK (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),

  title         TEXT NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
  department    TEXT NOT NULL CHECK (department IN ('medicine', 'surgery')),

  -- Which examination the case is pitched at. TEXT + CHECK rather than an enum,
  -- as everywhere else here — paediatrics and O&G are coming and a CHECK is a
  -- one-line migration where an enum is not.
  exam_target   TEXT NOT NULL DEFAULT 'mbbs_finals'
                  CHECK (exam_target IN ('mbbs_finals', 'wacs_primaries', 'osce')),
  difficulty    TEXT NOT NULL DEFAULT 'standard'
                  CHECK (difficulty IN ('introductory', 'standard', 'advanced')),

  -- draft            being written or AI-drafted
  -- in_review        with a doctor
  -- changes_requested a reviewer sent it back
  -- published        students can see it
  -- retired          pulled; existing sessions finish, no new ones start
  --
  -- `retired` is why a disputed case never needs a deploy to withdraw.
  status        TEXT NOT NULL DEFAULT 'draft'
                  CHECK (status IN ('draft', 'in_review', 'changes_requested',
                                    'published', 'retired')),

  -- The working copy. The published copy lives in clinical_case_revisions and
  -- is immutable; this one is edited freely.
  blueprint     JSONB NOT NULL DEFAULT '{}'::jsonb,

  -- Last validator verdict for the working copy: {ok, errors[], warnings[],
  -- doses[], validator_version, blueprint_version}. Written by the API on every
  -- save so the editor can show problems inline, and read by the publish gate
  -- below, which refuses anything whose `ok` is not true.
  validation    JSONB NOT NULL DEFAULT '{}'::jsonb,

  -- Which published revision is live. NULL until first publish.
  live_revision_id UUID,

  created_by    UUID REFERENCES public.profiles(id) ON DELETE SET NULL,

  -- Clinical sign-off. Cleared by the trigger in §5 the moment the blueprint
  -- changes, so a reviewer's name can never sit against text they did not read.
  reviewed_by           UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reviewed_at           TIMESTAMPTZ,
  reviewer_credentials  TEXT,
  review_notes          TEXT,

  -- Every dose-shaped token the validator found, each ticked by the reviewer.
  -- The runtime strips any dose in generated text it cannot trace back to this
  -- list, so an unconfirmed dose can never reach a student.
  doses_confirmed       JSONB NOT NULL DEFAULT '[]'::jsonb,

  published_at  TIMESTAMPTZ,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  -- A published case must carry its sign-off. Enforced by the constraint as
  -- well as by publish_clinical_case(), because a direct UPDATE by an admin
  -- would otherwise route around the function.
  CONSTRAINT clinical_cases_published_is_reviewed CHECK (
    status <> 'published'
    OR (reviewed_by IS NOT NULL
        AND reviewed_at IS NOT NULL
        AND live_revision_id IS NOT NULL)
  )
);

CREATE INDEX IF NOT EXISTS idx_clinical_cases_published
  ON public.clinical_cases (department, published_at DESC)
  WHERE status = 'published';

CREATE INDEX IF NOT EXISTS idx_clinical_cases_queue
  ON public.clinical_cases (updated_at DESC)
  WHERE status IN ('draft', 'in_review', 'changes_requested');


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. IMMUTABLE PUBLISHED REVISIONS
-- ═══════════════════════════════════════════════════════════════════════════
--
-- One row per publish. Never updated, never deleted while a session points at
-- it. This is what makes the blueprint cacheable forever by revision_id and
-- what stops a republish moving a live student's mark scheme.

CREATE TABLE IF NOT EXISTS public.clinical_case_revisions (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  case_id         UUID NOT NULL REFERENCES public.clinical_cases(id) ON DELETE CASCADE,

  -- 1, 2, 3 … per case. What a reviewer cites.
  revision        INTEGER NOT NULL CHECK (revision > 0),

  blueprint       JSONB NOT NULL,

  -- Frozen copies of the sign-off as it stood at publish, so the case row can
  -- move on without rewriting history.
  reviewed_by           UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  reviewed_at           TIMESTAMPTZ,
  reviewer_credentials  TEXT,

  -- Which validator passed it. A rule added later can invalidate a previously
  -- valid revision; this is how that is diagnosed rather than guessed at.
  validator_version     INTEGER,
  blueprint_version     INTEGER,

  -- Derived once at publish and stored, so the runtime never recomputes them:
  --   keyterms  the Deepgram keyterm list for this case (<=100 terms)
  --   cue_count how many spoken phrases the matcher has, for the dashboard
  keyterms        JSONB NOT NULL DEFAULT '[]'::jsonb,
  cue_count       INTEGER NOT NULL DEFAULT 0,

  published_by    UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  UNIQUE (case_id, revision)
);

CREATE INDEX IF NOT EXISTS idx_case_revisions_case
  ON public.clinical_case_revisions (case_id, revision DESC);

-- Deferred so both tables exist first.
ALTER TABLE public.clinical_cases
  DROP CONSTRAINT IF EXISTS clinical_cases_live_revision_fk;
ALTER TABLE public.clinical_cases
  ADD CONSTRAINT clinical_cases_live_revision_fk
  FOREIGN KEY (live_revision_id)
  REFERENCES public.clinical_case_revisions(id) ON DELETE SET NULL;


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. PRE-GENERATED SPEECH
-- ═══════════════════════════════════════════════════════════════════════════
--
-- The patient speaks. Every line they can say, every examination finding and
-- every investigation result is reviewed text that never varies, so its audio
-- is generated once per revision and served from Storage thereafter.
--
-- Keyed on (revision_id, content_id) rather than on a hash of the text: the
-- content id is what the runtime has in hand when it needs the clip, and a
-- revision is immutable so the text behind a given pair cannot change.

CREATE TABLE IF NOT EXISTS public.clinical_case_audio (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  revision_id   UUID NOT NULL REFERENCES public.clinical_case_revisions(id) ON DELETE CASCADE,

  -- The blueprint content id: 'hpc_shift', 'ex_scrotum', 'inv_fbc'.
  content_id    TEXT NOT NULL CHECK (content_id ~ '^[a-z0-9]+(_[a-z0-9]+)*$'),

  -- Which string of that entry was spoken. An investigation has both a result
  -- and (debrief-only) an interpretation; they are different clips.
  field         TEXT NOT NULL DEFAULT 'patient_says'
                  CHECK (field IN ('patient_says', 'finding', 'result')),

  -- Path in Supabase Storage, not a signed URL: URLs expire, the object does not.
  storage_path  TEXT NOT NULL,
  voice         TEXT NOT NULL,
  duration_ms   INTEGER CHECK (duration_ms IS NULL OR duration_ms >= 0),
  char_count    INTEGER,

  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  UNIQUE (revision_id, content_id, field)
);

CREATE INDEX IF NOT EXISTS idx_case_audio_revision
  ON public.clinical_case_audio (revision_id);


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. ROW LEVEL SECURITY
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Students read PUBLISHED cases only. A draft is unreviewed medical content and
-- must be invisible to them — the single most important policy in this file.
--
-- Nobody but an admin writes anything here. There is deliberately no author
-- INSERT policy: cases are minted by the API with the service role, which is
-- what runs the validator. A client that could insert could create a case that
-- never passed it.

ALTER TABLE public.clinical_cases          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinical_case_revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinical_case_audio     ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "clinical_cases_select_published" ON public.clinical_cases;
CREATE POLICY "clinical_cases_select_published" ON public.clinical_cases
  FOR SELECT USING (status = 'published' OR public.is_admin());

DROP POLICY IF EXISTS "clinical_cases_admin_write" ON public.clinical_cases;
CREATE POLICY "clinical_cases_admin_write" ON public.clinical_cases
  FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

-- A revision is readable when its case is. The subquery is on clinical_cases,
-- never on profiles — the recursion that 005 exists to prevent.
DROP POLICY IF EXISTS "case_revisions_select" ON public.clinical_case_revisions;
CREATE POLICY "case_revisions_select" ON public.clinical_case_revisions
  FOR SELECT USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.clinical_cases c
      WHERE c.id = clinical_case_revisions.case_id
        AND c.status = 'published'
    )
  );

DROP POLICY IF EXISTS "case_revisions_admin_write" ON public.clinical_case_revisions;
CREATE POLICY "case_revisions_admin_write" ON public.clinical_case_revisions
  FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "case_audio_select" ON public.clinical_case_audio;
CREATE POLICY "case_audio_select" ON public.clinical_case_audio
  FOR SELECT USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.clinical_case_revisions r
      JOIN public.clinical_cases c ON c.id = r.case_id
      WHERE r.id = clinical_case_audio.revision_id
        AND c.status = 'published'
    )
  );

DROP POLICY IF EXISTS "case_audio_admin_write" ON public.clinical_case_audio;
CREATE POLICY "case_audio_admin_write" ON public.clinical_case_audio
  FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. EDITING A BLUEPRINT REVOKES ITS SIGN-OFF
-- ═══════════════════════════════════════════════════════════════════════════
--
-- The quiet gate, and the one that matters most. Any change to `blueprint`
-- clears the reviewer, the confirmed doses and the validation verdict, and
-- knocks a published case back to changes_requested. A reviewer's name must
-- never sit against text they did not read, and a dose must never be live on
-- the strength of a tick given to a previous wording.

CREATE OR REPLACE FUNCTION public.clinical_cases_touch()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := NOW();

  IF TG_OP = 'UPDATE' AND NEW.blueprint IS DISTINCT FROM OLD.blueprint THEN
    NEW.reviewed_by          := NULL;
    NEW.reviewed_at          := NULL;
    NEW.reviewer_credentials := NULL;
    NEW.doses_confirmed      := '[]'::jsonb;
    NEW.validation           := '{}'::jsonb;

    IF OLD.status = 'published' THEN
      NEW.status           := 'changes_requested';
      NEW.live_revision_id := NULL;
      NEW.published_at     := NULL;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_clinical_cases_touch ON public.clinical_cases;
CREATE TRIGGER trg_clinical_cases_touch
  BEFORE INSERT OR UPDATE ON public.clinical_cases
  FOR EACH ROW EXECUTE FUNCTION public.clinical_cases_touch();


-- A published revision is immutable. Not "by convention" — by trigger, because
-- a session's score is computed against it and an edit would rewrite the rules
-- a student was already marked under.
--
-- UPDATE only, deliberately. Firing on DELETE too would make any case that had
-- ever been published undeletable, because clinical_cases cascades to this
-- table — an admin could not clean up even a published case with no sessions.
-- Deletion is already protected where it counts: clinical_case_sessions
-- references a revision ON DELETE RESTRICT, so a revision someone was actually
-- marked against cannot be removed.
CREATE OR REPLACE FUNCTION public.clinical_case_revisions_immutable()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION
    'clinical_case_revisions is append-only: revision % of case % cannot be edited.',
    OLD.revision, OLD.case_id
    USING HINT = 'Publish a new revision instead.';
END;
$$;

DROP TRIGGER IF EXISTS trg_case_revisions_immutable ON public.clinical_case_revisions;
CREATE TRIGGER trg_case_revisions_immutable
  BEFORE UPDATE ON public.clinical_case_revisions
  FOR EACH ROW EXECUTE FUNCTION public.clinical_case_revisions_immutable();


-- ═══════════════════════════════════════════════════════════════════════════
-- 6. PUBLISHING
-- ═══════════════════════════════════════════════════════════════════════════
--
-- The hard gate. Everything a student sees passes through here, so it refuses
-- rather than warns: an invalid blueprint, an unsigned case, or an unconfirmed
-- dose stops publication dead.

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

  IF v_case.reviewed_by IS NULL OR v_case.reviewed_at IS NULL THEN
    RAISE EXCEPTION 'Case % has no clinical sign-off.', v_case.slug
      USING HINT = 'A doctor must review and sign the case before it can publish.';
  END IF;

  -- Every dose the validator found must have been ticked. The runtime strips
  -- any dose it cannot trace to this list, so publishing with unconfirmed
  -- doses would silently mute part of the management plan.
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

  -- Bypasses clinical_cases_touch's revocation branch because `blueprint` is
  -- untouched here — only the pointer to it moves.
  UPDATE public.clinical_cases
     SET status           = 'published',
         live_revision_id = v_revision_id,
         published_at     = NOW()
   WHERE id = p_case_id;

  RETURN v_revision_id;
END;
$$;

REVOKE ALL ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) FROM anon;
REVOKE ALL ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.publish_clinical_case(UUID, UUID, JSONB, INTEGER) TO service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 7. THE CATALOGUE
-- ═══════════════════════════════════════════════════════════════════════════
--
-- What the case-picker screen needs, and nothing more. The blueprint is large
-- and every field in it is either the answer or the mark scheme, so the list
-- endpoint must never select it.

CREATE OR REPLACE VIEW public.clinical_case_cards AS
SELECT
  c.id,
  c.slug,
  c.title,
  c.department,
  c.exam_target,
  c.difficulty,
  c.live_revision_id,
  c.published_at,
  r.cue_count,
  COALESCE(jsonb_array_length(r.blueprint -> 'scoring' -> 'items'), 0) AS rubric_items
FROM public.clinical_cases c
LEFT JOIN public.clinical_case_revisions r ON r.id = c.live_revision_id
WHERE c.status = 'published';

GRANT SELECT ON public.clinical_case_cards TO authenticated, service_role;

COMMENT ON VIEW public.clinical_case_cards IS
  'Published cases for the picker. Deliberately excludes blueprint — it holds the diagnosis and the marking scheme.';
