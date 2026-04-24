-- ============================================================
-- Migration 040: Competitions + Questions
-- Sits on top of 039_organizations.sql
-- ============================================================

-- 1. Competitions
CREATE TABLE public.competitions (
  id                       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id                   UUID NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  title                    TEXT NOT NULL,
  description              TEXT,
  banner_url               TEXT,
  -- scheduling
  starts_at                TIMESTAMPTZ,
  ends_at                  TIMESTAMPTZ,
  duration_seconds         INTEGER NOT NULL DEFAULT 1800   -- 30 min default
                             CHECK (duration_seconds BETWEEN 300 AND 14400),
  -- access
  visibility               TEXT NOT NULL DEFAULT 'invite_only'
                             CHECK (visibility IN ('public', 'invite_only')),
  invite_code              TEXT UNIQUE,
  eligibility_email_domain TEXT,                           -- e.g. 'unical.edu.ng'
  max_participants         INTEGER,
  -- behaviour
  randomize_questions      BOOLEAN NOT NULL DEFAULT TRUE,
  randomize_options        BOOLEAN NOT NULL DEFAULT TRUE,
  show_explanations        BOOLEAN NOT NULL DEFAULT TRUE,  -- shown after submission
  -- lifecycle
  status                   TEXT NOT NULL DEFAULT 'draft'
                             CHECK (status IN ('draft', 'published', 'live', 'ended', 'cancelled')),
  published_at             TIMESTAMPTZ,
  created_by               UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at               TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at               TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  -- scheduling constraint
  CONSTRAINT ends_after_starts CHECK (ends_at IS NULL OR starts_at IS NULL OR ends_at > starts_at)
);

CREATE INDEX idx_competitions_org_id     ON public.competitions (org_id);
CREATE INDEX idx_competitions_status     ON public.competitions (status);
CREATE INDEX idx_competitions_starts_at  ON public.competitions (starts_at);

-- 2. Competition questions
CREATE TABLE public.competition_questions (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id  UUID NOT NULL REFERENCES public.competitions(id) ON DELETE CASCADE,
  question_text   TEXT NOT NULL,
  options         JSONB NOT NULL,      -- array of 4 strings: ["opt A", "opt B", "opt C", "opt D"]
  correct_option  INTEGER NOT NULL     -- 0-indexed: 0=A, 1=B, 2=C, 3=D
                    CHECK (correct_option BETWEEN 0 AND 3),
  explanation     TEXT,
  topic           TEXT,
  difficulty      TEXT DEFAULT 'medium'
                    CHECK (difficulty IN ('easy', 'medium', 'hard')),
  display_order   INTEGER NOT NULL DEFAULT 0,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_comp_questions_competition_id ON public.competition_questions (competition_id);
CREATE INDEX idx_comp_questions_order          ON public.competition_questions (competition_id, display_order);

-- 3. Helper: is user an org member with at least the given role?
--    (reuses has_org_role from 039 — no need to redefine)

-- 4. RLS: competitions
ALTER TABLE public.competitions ENABLE ROW LEVEL SECURITY;

-- Platform admins see everything
-- Org members see their own org's competitions
CREATE POLICY "comp_select"
  ON public.competitions FOR SELECT
  USING (
    public.is_platform_admin()
    OR public.has_org_role(org_id, 'viewer')
  );

-- Only editors/owners can create competitions
CREATE POLICY "comp_insert"
  ON public.competitions FOR INSERT
  WITH CHECK (
    public.is_platform_admin()
    OR public.has_org_role(org_id, 'editor')
  );

-- Only editors/owners can edit; can't edit a live/ended competition (except admin)
CREATE POLICY "comp_update"
  ON public.competitions FOR UPDATE
  USING (
    public.is_platform_admin()
    OR (public.has_org_role(org_id, 'editor') AND status NOT IN ('live', 'ended'))
  )
  WITH CHECK (
    public.is_platform_admin()
    OR (public.has_org_role(org_id, 'editor') AND status NOT IN ('live', 'ended'))
  );

CREATE POLICY "comp_delete"
  ON public.competitions FOR DELETE
  USING (
    public.is_platform_admin()
    OR (public.has_org_role(org_id, 'owner') AND status = 'draft')
  );

-- 5. RLS: competition_questions
ALTER TABLE public.competition_questions ENABLE ROW LEVEL SECURITY;

CREATE POLICY "comp_q_select"
  ON public.competition_questions FOR SELECT
  USING (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND (public.has_org_role(c.org_id, 'viewer') OR c.status IN ('published', 'live', 'ended'))
    )
  );

CREATE POLICY "comp_q_insert"
  ON public.competition_questions FOR INSERT
  WITH CHECK (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND public.has_org_role(c.org_id, 'editor')
        AND c.status NOT IN ('live', 'ended')
    )
  );

CREATE POLICY "comp_q_update"
  ON public.competition_questions FOR UPDATE
  USING (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND public.has_org_role(c.org_id, 'editor')
        AND c.status NOT IN ('live', 'ended')
    )
  );

CREATE POLICY "comp_q_delete"
  ON public.competition_questions FOR DELETE
  USING (
    public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.competitions c
      WHERE c.id = competition_id
        AND public.has_org_role(c.org_id, 'editor')
        AND c.status NOT IN ('live', 'ended')
    )
  );

-- 6. Auto-generate a random invite code on insert when visibility = 'invite_only'
CREATE OR REPLACE FUNCTION public.generate_invite_code()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.visibility = 'invite_only' AND NEW.invite_code IS NULL THEN
    NEW.invite_code := upper(substring(replace(gen_random_uuid()::text, '-', '') FROM 1 FOR 8));
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER competitions_invite_code
  BEFORE INSERT ON public.competitions
  FOR EACH ROW EXECUTE FUNCTION public.generate_invite_code();

-- 7. Auto-update updated_at
CREATE OR REPLACE FUNCTION public.touch_competitions_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

CREATE TRIGGER competitions_updated_at
  BEFORE UPDATE ON public.competitions
  FOR EACH ROW EXECUTE FUNCTION public.touch_competitions_updated_at();

-- 8. Handy view: competition summary with question count
CREATE VIEW public.competition_summary AS
SELECT
  c.*,
  COUNT(q.id)::INTEGER AS question_count
FROM public.competitions c
LEFT JOIN public.competition_questions q ON q.competition_id = c.id
GROUP BY c.id;