-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 102 — Campaign weeks, winners, payouts, and the user-facing tracker
--
-- 092 built the read side of the weekly ₦10,000 quiz: who qualifies *right
-- now*. That is enough to look at a dashboard and not enough to pay anyone.
-- Eligibility there is recomputed live on every call, so yesterday's answer is
-- unrecoverable, "the top 20" is whatever the leaderboard says this second,
-- and the one rule with real money behind it — a past winner sits out two
-- weeks — has no data to read. This migration is the write side.
--
-- Eight decisions worth recording:
--
--   1. A week is a row, not a date range computed at query time. Eligibility
--      in 092 is a point-in-time snapshot; two calls a day apart disagree, and
--      neither is wrong. Once money is attached, "who was in during week 3"
--      has to be a fact someone recorded, not a query someone re-runs. Hence
--      campaign_weeks + campaign_entries, frozen once per week and never
--      recomputed.
--
--   2. The rules are frozen onto the week, not read from a constant. min_streak,
--      the plan sources, the cooldown length and every prize amount live on
--      campaign_weeks. Changing the bar in week 7 must not retroactively
--      rewrite who was eligible in week 3 — a ledger you can rewrite by
--      editing a default is not a ledger.
--
--   3. Identity is snapshotted onto the entry and the winner, not joined.
--      A display name, an email or a phone number can change between the draw
--      and the bank transfer. The payout record has to read the way it read on
--      the day, so campaign_entries and campaign_winners carry their own
--      copies and the FKs to profiles are ON DELETE SET NULL — the ledger
--      outlives the account, exactly as referral_rewards (091) does.
--
--   4. The draw is reproducible by someone who does not trust us. setseed() +
--      random() is tied to a Postgres build and cannot be checked from
--      outside the database, so a disputing user has no recourse but our word.
--      Instead the pool is ordered by md5(seed || ':' || user_id), which is
--      three lines in Python, JS or Dart. The seed is committed (hash
--      published) before the draw and revealed after, so it cannot be swapped
--      once the pool is visible, and the exact pool is stored alongside it so
--      verification never depends on re-deriving a leaderboard that has since
--      moved.
--
--   5. Every write goes through a function; no table here has an INSERT,
--      UPDATE or DELETE policy for anybody. A self-writable winners table is a
--      self-writable bank transfer. Reads are admin-only, and the only thing a
--      normal user can see is their own status through my_campaign_status().
--
--   6. Snapshotting and drawing are idempotent, because a cron retries. Both
--      take FOR UPDATE on their week and return the existing result rather
--      than producing a second one; the unique constraints are the backstop.
--      A second draw for the same week is the failure mode that pays ₦2,000
--      twice, so it is closed in two independent places.
--
--   7. A cooldown exclusion is recorded, not filtered away. Someone blocked by
--      a past win is stored with eligible = FALSE and a reason, following 092
--      §5's logic: the rule with money behind it should be a decision you can
--      see, not a row that silently isn't there.
--
--   8. my_campaign_status() does not expose active_days_7d, and that omission
--      is deliberate — see §9 below.
--
-- Depends on: 001 (profiles), 005 (is_admin), 041 (competition_attempts),
--             068 (call_edge_function), 074 (admin_audit_log), 080
--             (is_service_context), 091 (referral_accounts), 092 (campaign
--             readers), 095 (billing_cycle, campaign_plan_source/6), 098
--             (notifications).
-- ─────────────────────────────────────────────────────────────────────────────


-- ═══════════════════════════════════════════════════════════════════════════
-- 1. campaign_weeks — the week identity
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.campaign_weeks (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  week_number        INT  NOT NULL UNIQUE CHECK (week_number BETWEEN 1 AND 52),
  starts_on          DATE NOT NULL UNIQUE,
  ends_on            DATE NOT NULL,

  -- Decision 2: the rules, frozen per week.
  min_streak         INT    NOT NULL DEFAULT 7  CHECK (min_streak >= 1),
  plan_sources       TEXT[] NOT NULL DEFAULT ARRAY['paid'],
  cooldown_weeks     INT    NOT NULL DEFAULT 2  CHECK (cooldown_weeks >= 0),
  currency           TEXT   NOT NULL DEFAULT 'NGN',
  top_prize_amount   NUMERIC(12,2) NOT NULL DEFAULT 6000 CHECK (top_prize_amount >= 0),
  draw_prize_amount  NUMERIC(12,2) NOT NULL DEFAULT 2000 CHECK (draw_prize_amount >= 0),
  draw_prize_count   INT    NOT NULL DEFAULT 2  CHECK (draw_prize_count >= 0),
  draw_pool_size     INT    NOT NULL DEFAULT 20 CHECK (draw_pool_size >= 1),

  -- The quiz that decides the top score. NULL until someone authors one.
  competition_id     UUID REFERENCES public.competitions(id) ON DELETE SET NULL,

  -- scheduled → open → locked (entries frozen) → drawn → paid.
  -- cancelled is terminal and never deletes rows.
  status             TEXT NOT NULL DEFAULT 'scheduled'
                       CHECK (status IN ('scheduled','open','locked','drawn','paid','cancelled')),
  entries_frozen_at  TIMESTAMPTZ,
  entry_count        INT,
  drawn_at           TIMESTAMPTZ,
  notes              TEXT,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT campaign_weeks_span          CHECK (ends_on = starts_on + 6),
  CONSTRAINT campaign_weeks_starts_monday CHECK (EXTRACT(ISODOW FROM starts_on) = 1)
);

CREATE INDEX IF NOT EXISTS campaign_weeks_starts_idx
  ON public.campaign_weeks (starts_on DESC);

-- The campaign runs 11 weeks, Mon 2026-09-14 → Sun 2026-11-29.
--
-- It was scoped as 12 weeks, but the twelfth would have been Mon 2026-09-07 →
-- Sun 2026-09-13 and none of this existed to run it. The end date is the half
-- that is already public ("the last quiz is Sunday 29 November 2026", in
-- marketing/examsaver-september-story.html), so the end date is what is held
-- fixed and the count is what gives. Anchoring the arithmetic on ends_on
-- rather than on a start date keeps that promise stated exactly once.
INSERT INTO public.campaign_weeks (week_number, starts_on, ends_on)
SELECT n,
       DATE '2026-11-29' - ((11 - n) * 7) - 6,
       DATE '2026-11-29' - ((11 - n) * 7)
FROM generate_series(1, 11) AS n
ON CONFLICT (week_number) DO NOTHING;


-- ═══════════════════════════════════════════════════════════════════════════
-- 2. campaign_entries — the frozen entry set
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.campaign_entries (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  week_id            UUID NOT NULL REFERENCES public.campaign_weeks(id) ON DELETE CASCADE,
  user_id            UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,

  -- Decision 3: snapshotted identity.
  display_name       TEXT,
  username           TEXT,
  email              TEXT,
  phone              TEXT,
  plan               TEXT,
  plan_status        TEXT,
  plan_source        TEXT,
  billing_cycle      TEXT,
  current_period_end TIMESTAMPTZ,

  streak             INT  NOT NULL,
  streak_last_date   DATE,
  studied_today      BOOLEAN,
  freeze_active      BOOLEAN,

  -- Advisory only, per 092 §4. Stored so a human can look before paying;
  -- never read by any gate in this file, and never returned to a user.
  active_days_7d     INT,
  quizzes_7d         INT,
  xp                 INT,

  eligible           BOOLEAN NOT NULL DEFAULT TRUE,
  exclusion_reason   TEXT CHECK (exclusion_reason IN ('cooldown','banned','manual')),
  snapshot_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  UNIQUE (week_id, user_id)
);

CREATE INDEX IF NOT EXISTS campaign_entries_week_idx
  ON public.campaign_entries (week_id, eligible);
CREATE INDEX IF NOT EXISTS campaign_entries_user_idx
  ON public.campaign_entries (user_id, snapshot_at DESC);


-- ═══════════════════════════════════════════════════════════════════════════
-- 3. campaign_winners — the payout ledger
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.campaign_winners (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  -- RESTRICT, not CASCADE: a week that has paid out cannot be deleted.
  week_id           UUID NOT NULL REFERENCES public.campaign_weeks(id) ON DELETE RESTRICT,
  entry_id          UUID REFERENCES public.campaign_entries(id) ON DELETE SET NULL,
  user_id           UUID REFERENCES public.profiles(id) ON DELETE SET NULL,

  payee_name        TEXT,
  payee_email       TEXT,
  payee_phone       TEXT,

  prize_tier        TEXT NOT NULL CHECK (prize_tier IN ('top_score','draw')),
  amount            NUMERIC(12,2) NOT NULL CHECK (amount > 0),
  currency          TEXT NOT NULL DEFAULT 'NGN',

  selection_method  TEXT NOT NULL
                      CHECK (selection_method IN ('top_score','seeded_draw','manual')),
  score             NUMERIC,
  score_rank        INT,
  draw_rank         INT,
  reason            TEXT NOT NULL,

  -- Manual today. Shaped so a Flutterwave Transfers integration is a code
  -- change rather than another migration.
  payout_provider   TEXT NOT NULL DEFAULT 'manual'
                      CHECK (payout_provider IN ('manual','flutterwave')),
  payout_status     TEXT NOT NULL DEFAULT 'pending'
                      CHECK (payout_status IN
                        ('pending','processing','paid','failed','reversed','cancelled')),
  payout_reference  TEXT,
  payout_amount     NUMERIC(12,2),
  payout_fee        NUMERIC(12,2),
  payout_response   JSONB,
  bank_name         TEXT,
  bank_code         TEXT,
  account_name      TEXT,
  account_number    TEXT,
  paid_at           TIMESTAMPTZ,
  paid_by           UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  paid_by_email     TEXT,
  failure_reason    TEXT,

  created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  -- One prize per person per week, whichever tier it came from.
  UNIQUE (week_id, user_id)
);

-- Decision 6's backstop: exactly one top-score winner per week, enforced by
-- the database rather than by the function that means well.
CREATE UNIQUE INDEX IF NOT EXISTS campaign_winners_one_top_score
  ON public.campaign_winners (week_id) WHERE prize_tier = 'top_score';

CREATE INDEX IF NOT EXISTS campaign_winners_unpaid_idx
  ON public.campaign_winners (payout_status, created_at) WHERE payout_status <> 'paid';
CREATE INDEX IF NOT EXISTS campaign_winners_user_idx
  ON public.campaign_winners (user_id);
CREATE INDEX IF NOT EXISTS campaign_winners_week_idx
  ON public.campaign_winners (week_id);


-- ═══════════════════════════════════════════════════════════════════════════
-- 4. campaign_payout_events — the append-only money-out trail
-- ═══════════════════════════════════════════════════════════════════════════
--
-- campaign_winners carries current state so reads are cheap; this is the
-- history behind it. A reversal writes a negative-amount row and flips the
-- status — the referral_rewards (091) clawback habit, applied to cash. Nothing
-- here is ever updated or deleted.
--
-- week_id and user_id are deliberately NOT foreign keys, following
-- admin_audit_log (074): deleting an account must not erase the record that we
-- paid it.

CREATE TABLE IF NOT EXISTS public.campaign_payout_events (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  winner_id    UUID REFERENCES public.campaign_winners(id) ON DELETE SET NULL,
  week_id      UUID,
  user_id      UUID,
  payee_email  TEXT,
  from_status  TEXT,
  to_status    TEXT NOT NULL,
  amount       NUMERIC(12,2) NOT NULL,
  currency     TEXT NOT NULL,
  provider     TEXT,
  reference    TEXT,
  reason       TEXT NOT NULL,
  actor_id     UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  actor_email  TEXT,
  metadata     JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS campaign_payout_events_winner_idx
  ON public.campaign_payout_events (winner_id, created_at DESC);
CREATE INDEX IF NOT EXISTS campaign_payout_events_week_idx
  ON public.campaign_payout_events (week_id, created_at DESC);


-- ═══════════════════════════════════════════════════════════════════════════
-- 5. campaign_draws — the auditable draw
-- ═══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS public.campaign_draws (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  week_id        UUID NOT NULL UNIQUE REFERENCES public.campaign_weeks(id) ON DELETE CASCADE,
  algorithm      TEXT NOT NULL DEFAULT 'md5-order-v1',
  seed           TEXT NOT NULL,
  seed_hash      TEXT NOT NULL,
  committed_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  pool_user_ids  UUID[] NOT NULL DEFAULT '{}',
  pool_size      INT    NOT NULL DEFAULT 0,
  winners_count  INT    NOT NULL DEFAULT 0,
  executed_at    TIMESTAMPTZ,
  executed_by    UUID REFERENCES public.profiles(id) ON DELETE SET NULL
);


-- ═══════════════════════════════════════════════════════════════════════════
-- 6. RLS — read-only for admins, write-only through functions
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Decision 5. Note what is absent: there is no INSERT, UPDATE or DELETE policy
-- on any of these tables, for any role. Every write in this file happens
-- inside a SECURITY DEFINER function that checks is_admin() first.

ALTER TABLE public.campaign_weeks         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campaign_entries       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campaign_winners       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campaign_payout_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campaign_draws         ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS campaign_weeks_admin_read         ON public.campaign_weeks;
DROP POLICY IF EXISTS campaign_entries_admin_read       ON public.campaign_entries;
DROP POLICY IF EXISTS campaign_winners_admin_read       ON public.campaign_winners;
DROP POLICY IF EXISTS campaign_payout_events_admin_read ON public.campaign_payout_events;
DROP POLICY IF EXISTS campaign_draws_admin_read         ON public.campaign_draws;

CREATE POLICY campaign_weeks_admin_read ON public.campaign_weeks
  FOR SELECT USING (public.is_admin());
CREATE POLICY campaign_entries_admin_read ON public.campaign_entries
  FOR SELECT USING (public.is_admin());
CREATE POLICY campaign_winners_admin_read ON public.campaign_winners
  FOR SELECT USING (public.is_admin());
CREATE POLICY campaign_payout_events_admin_read ON public.campaign_payout_events
  FOR SELECT USING (public.is_admin());
-- The seed column lives here, so even an admin reads draws through the
-- functions below rather than selecting the table before a draw has run.
CREATE POLICY campaign_draws_admin_read ON public.campaign_draws
  FOR SELECT USING (public.is_admin());


-- ═══════════════════════════════════════════════════════════════════════════
-- 7. Primitives
-- ═══════════════════════════════════════════════════════════════════════════

-- The draw ordering, stated once. IMMUTABLE and granted to everyone on
-- purpose: this is the function a sceptical user reimplements to check that
-- the winners we published are the winners the seed produces.
CREATE OR REPLACE FUNCTION public.campaign_draw_token(p_seed TEXT, p_user UUID)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT md5(p_seed || ':' || p_user::TEXT);
$$;

COMMENT ON FUNCTION public.campaign_draw_token(TEXT, UUID) IS
  'Deterministic draw ordering key: md5(seed || '':'' || user_id). Verify a '
  'draw by recomputing this for every id in campaign_draws.pool_user_ids and '
  'sorting ascending; the first winners_count entries are the winners.';


-- Total answering time for a competition attempt, used to break a score tie.
-- Returns 0 when the answers array is missing or malformed, which sorts a
-- broken attempt first — deliberately, since a missing time is not evidence
-- against the student.
CREATE OR REPLACE FUNCTION public.campaign_attempt_time_ms(p_answers JSONB)
RETURNS BIGINT
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT COALESCE(SUM((a ->> 'time_taken_ms')::BIGINT), 0)::BIGINT
  FROM jsonb_array_elements(
         CASE WHEN jsonb_typeof(p_answers) = 'array' THEN p_answers ELSE '[]'::jsonb END
       ) AS a
  WHERE jsonb_typeof(a) = 'object'
    AND (a ->> 'time_taken_ms') ~ '^[0-9]+$';
$$;


CREATE OR REPLACE FUNCTION public.campaign_week_for(p_on DATE DEFAULT CURRENT_DATE)
RETURNS public.campaign_weeks
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT w.* FROM public.campaign_weeks w
  WHERE p_on BETWEEN w.starts_on AND w.ends_on
    AND w.status <> 'cancelled'
  LIMIT 1;
$$;


-- Has this user won recently enough to sit out the week starting p_week_start?
--
-- "Sits out 2 weeks" means: won in week N, excluded from N+1 and N+2, back in
-- for N+3. So the question is whether any win falls in the p_weeks weeks
-- immediately before this one.
CREATE OR REPLACE FUNCTION public.campaign_is_in_cooldown(
  p_user       UUID,
  p_week_start DATE,
  p_weeks      INT DEFAULT 2
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(p_weeks, 0) > 0 AND EXISTS (
    SELECT 1
    FROM public.campaign_winners cw
    JOIN public.campaign_weeks   w ON w.id = cw.week_id
    WHERE cw.user_id = p_user
      -- A cancelled payout never happened, so it never costs an entry.
      AND cw.payout_status <> 'cancelled'
      AND w.starts_on >= p_week_start - (p_weeks * 7)
      AND w.starts_on <  p_week_start
  );
$$;


-- The first Monday this user is eligible again, or NULL if they are not
-- sitting out. This is the date the in-app tracker shows.
CREATE OR REPLACE FUNCTION public.campaign_cooldown_until(
  p_user  UUID,
  p_weeks INT DEFAULT 2
)
RETURNS DATE
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT MAX(w.starts_on + ((COALESCE(p_weeks, 2) + 1) * 7))::DATE
  FROM public.campaign_winners cw
  JOIN public.campaign_weeks   w ON w.id = cw.week_id
  WHERE cw.user_id = p_user
    AND cw.payout_status <> 'cancelled'
    AND w.starts_on + ((COALESCE(p_weeks, 2) + 1) * 7) > CURRENT_DATE;
$$;


-- ═══════════════════════════════════════════════════════════════════════════
-- 7a. Grants on the primitives
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Every REVOKE in this file names `anon` explicitly, and that is load-bearing.
-- Supabase ships
--
--     ALTER DEFAULT PRIVILEGES IN SCHEMA public
--       GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
--
-- so a new function in public is granted to `anon` as its own role. Revoking
-- from PUBLIC removes only the pseudo-role grant and leaves that one standing —
-- the mistake migration 103 was written to undo across the streak RPCs.
--
-- The functions below have no admin check in their bodies, so the grant is the
-- only thing standing between anon and them. campaign_is_in_cooldown and
-- campaign_cooldown_until take a user id as an argument and would otherwise let
-- anyone holding the app's anon key ask whether a given user won a prize.

REVOKE ALL ON FUNCTION public.campaign_attempt_time_ms(JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_attempt_time_ms(JSONB) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.campaign_week_for(DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_week_for(DATE) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.campaign_is_in_cooldown(UUID, DATE, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_is_in_cooldown(UUID, DATE, INT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.campaign_cooldown_until(UUID, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_cooldown_until(UUID, INT) TO authenticated, service_role;

-- campaign_draw_token is the exception, and deliberately so: it is pure md5
-- over its own arguments, reads nothing, and exists to be recomputed by anyone
-- checking a published draw. A verification primitive nobody can run verifies
-- nothing.


-- ═══════════════════════════════════════════════════════════════════════════
-- 8. campaign_eligible_users — re-stated with the cooldown
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Body is 095's, unchanged, plus two columns and a filter. DROP first: the
-- RETURNS TABLE gains columns and CREATE OR REPLACE cannot change a return
-- type — same reason 095 §6 had to.
--
-- campaign_eligibility_stats and campaign_conversion_targets are deliberately
-- left alone: a cooldown does not change what an upgrade pool or a re-engage
-- pool means, and rewriting them would be churn for no behaviour.

DROP FUNCTION IF EXISTS public.campaign_eligible_users(INT, TEXT[]);

CREATE OR REPLACE FUNCTION public.campaign_eligible_users(
  p_min_streak       INT     DEFAULT 7,
  p_sources          TEXT[]  DEFAULT ARRAY['paid'],
  p_exclude_cooldown BOOLEAN DEFAULT TRUE
)
RETURNS TABLE (
  user_id            UUID,
  display_name       TEXT,
  username           TEXT,
  email              TEXT,
  phone              TEXT,
  avatar_url         TEXT,
  plan               TEXT,
  plan_status        TEXT,
  plan_source        TEXT,
  billing_cycle      TEXT,
  current_period_end TIMESTAMPTZ,
  streak             INT,
  streak_last_date   DATE,
  studied_today      BOOLEAN,
  freeze_active      BOOLEAN,
  active_days_7d     INT,
  quizzes_7d         INT,
  xp                 INT,
  joined_at          TIMESTAMPTZ,
  in_cooldown        BOOLEAN,
  cooldown_until     DATE
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_week_start DATE;
  v_cooldown   INT;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  IF p_min_streak IS NULL OR p_min_streak < 1 THEN
    RAISE EXCEPTION 'p_min_streak must be at least 1.' USING ERRCODE = 'X0002';
  END IF;

  IF p_sources IS NULL OR cardinality(p_sources) = 0 THEN
    RAISE EXCEPTION 'p_sources must name at least one plan source.' USING ERRCODE = 'X0002';
  END IF;

  IF EXISTS (
    SELECT 1 FROM unnest(p_sources) s
    WHERE s NOT IN ('paid', 'trial', 'comped', 'bonus', 'none')
  ) THEN
    RAISE EXCEPTION 'p_sources may only contain paid, trial, comped, bonus or none.'
      USING ERRCODE = 'X0002';
  END IF;

  -- Cooldown is asked relative to the current week. A snapshot for some other
  -- week passes p_exclude_cooldown := FALSE and applies the rule itself
  -- against that week's start.
  SELECT w.starts_on, w.cooldown_weeks INTO v_week_start, v_cooldown
  FROM public.campaign_week_for(CURRENT_DATE) w;
  v_week_start := COALESCE(v_week_start, date_trunc('week', CURRENT_DATE)::DATE);
  v_cooldown   := COALESCE(v_cooldown, 2);

  RETURN QUERY
  WITH live AS (
    SELECT p.*
    FROM public.profiles p
    WHERE p.is_banned IS NOT TRUE
      AND p.streak >= p_min_streak
      AND p.streak_last_date >= CURRENT_DATE - 1
  ),
  activity AS (
    SELECT fe.user_id,
           COUNT(DISTINCT (fe.visited_at AT TIME ZONE 'UTC')::DATE)::INT AS days
    FROM public.feature_events fe
    WHERE fe.visited_at >= NOW() - INTERVAL '7 days'
      AND fe.feature = ANY (public.campaign_study_features())
      AND fe.user_id IN (SELECT l.id FROM live l)
    GROUP BY fe.user_id
  ),
  quizzes AS (
    SELECT qa.user_id, COUNT(*)::INT AS n
    FROM public.quiz_attempts qa
    WHERE qa.completed_at >= NOW() - INTERVAL '7 days'
      AND qa.user_id IN (SELECT l.id FROM live l)
    GROUP BY qa.user_id
  )
  SELECT
    l.id,
    l.display_name,
    l.username,
    l.email,
    l.phone,
    l.avatar_url,
    l.plan,
    l.plan_status,
    src.source,
    l.billing_cycle,
    l.current_period_end,
    l.streak,
    l.streak_last_date,
    (l.streak_last_date = CURRENT_DATE)                                    AS studied_today,
    (l.streak_frozen_until IS NOT NULL
       AND l.streak_frozen_until >= CURRENT_DATE)                          AS freeze_active,
    COALESCE(a.days, 0),
    COALESCE(q.n, 0),
    l.xp,
    l.created_at,
    cd.in_cooldown,
    public.campaign_cooldown_until(l.id, v_cooldown)
  FROM live l
  LEFT JOIN public.referral_accounts ra ON ra.user_id = l.id
  LEFT JOIN activity a  ON a.user_id = l.id
  LEFT JOIN quizzes  q  ON q.user_id = l.id
  CROSS JOIN LATERAL (
    SELECT public.campaign_plan_source(
             l.plan,
             l.plan_status,
             l.current_period_end,
             public.campaign_has_paid(l.id),
             ra.bonus_pro_until,
             l.billing_cycle
           ) AS source
  ) src
  CROSS JOIN LATERAL (
    SELECT public.campaign_is_in_cooldown(l.id, v_week_start, v_cooldown) AS in_cooldown
  ) cd
  WHERE src.source = ANY (p_sources)
    AND (NOT p_exclude_cooldown OR NOT cd.in_cooldown)
  ORDER BY l.streak DESC, l.xp DESC, l.created_at ASC;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_eligible_users(INT, TEXT[], BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_eligible_users(INT, TEXT[], BOOLEAN)
  TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 9. my_campaign_status — the only user-facing read
-- ═══════════════════════════════════════════════════════════════════════════
--
-- Decision 8, and the most important paragraph in this file:
--
-- active_days_7d is NOT in this payload. Not as a field the client happens to
-- ignore — absent, so it cannot be rendered by accident in six months. 092 §4
-- is explicit that the verified-day count is advisory and must never gate
-- anyone, because the promise made to users is "a 7-day streak" and the
-- promise is what must be honoured. A tracker that showed a verified-day
-- number would be telling a user they are not qualifying when the rules say
-- they are. days_to_qualify below is computed from profiles.streak and
-- nothing else.
--
-- blocked_reason precedence is banned → cooldown → plan → streak. Plan before
-- streak on purpose: to a free user with a nine-day streak the honest answer
-- is "you are already studying enough, you just need a plan", which is also
-- the only sentence on this screen that earns any money.
--
-- Takes the device's local date, for the reason 101 documents: CURRENT_DATE is
-- UTC, and a user in WAT at 00:30 is already on tomorrow.

CREATE OR REPLACE FUNCTION public.my_campaign_status(p_today TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user        UUID := auth.uid();
  v_today       DATE;
  v_week        public.campaign_weeks;
  v_weeks_total INT;
  v_profile     RECORD;
  v_source      TEXT;
  v_streak      INT;
  v_alive       BOOLEAN;
  v_qualifies   BOOLEAN;
  v_days        INT;
  v_cooldown    BOOLEAN := FALSE;
  v_cd_until    DATE;
  v_last_win    RECORD;
  v_blocked     TEXT;
  v_seed_hash   TEXT;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in to view your campaign status.' USING ERRCODE = 'X0001';
  END IF;

  BEGIN
    v_today := COALESCE(NULLIF(p_today, '')::DATE, CURRENT_DATE);
  EXCEPTION WHEN OTHERS THEN
    v_today := CURRENT_DATE;
  END;

  SELECT * INTO v_week FROM public.campaign_week_for(v_today);
  SELECT COUNT(*)::INT INTO v_weeks_total
  FROM public.campaign_weeks WHERE status <> 'cancelled';

  -- Outside the campaign window there is nothing on offer, and the app
  -- renders nothing. Every other field is still present so the client never
  -- has to branch on a missing key.
  IF v_week.id IS NULL THEN
    RETURN jsonb_build_object(
      'campaign', jsonb_build_object(
        'active', FALSE,
        'weeks_total', v_weeks_total,
        'ends_on', (SELECT MAX(ends_on) FROM public.campaign_weeks WHERE status <> 'cancelled')
      ),
      'streak',   '{}'::jsonb,
      'plan',     '{}'::jsonb,
      'entry',    jsonb_build_object('eligible', FALSE, 'blocked_reason', NULL),
      'cooldown', jsonb_build_object('active', FALSE),
      'prizes',   '{}'::jsonb,
      'draw',     '{}'::jsonb
    );
  END IF;

  SELECT p.plan, p.plan_status, p.current_period_end, p.billing_cycle,
         p.streak, p.streak_last_date, p.is_banned,
         ra.bonus_pro_until
    INTO v_profile
  FROM public.profiles p
  LEFT JOIN public.referral_accounts ra ON ra.user_id = p.id
  WHERE p.id = v_user;

  v_streak := COALESCE(v_profile.streak, 0);
  -- A streak counts as live if the user studied today or yesterday, matching
  -- the rule every 092 reader applies.
  v_alive  := v_profile.streak_last_date IS NOT NULL
              AND v_profile.streak_last_date >= v_today - 1;

  v_source := public.campaign_plan_source(
                v_profile.plan,
                v_profile.plan_status,
                v_profile.current_period_end,
                public.campaign_has_paid(v_user),
                v_profile.bonus_pro_until,
                v_profile.billing_cycle
              );
  v_qualifies := v_source = ANY (v_week.plan_sources);

  -- A dead streak restarts from zero, so the honest number of days left is the
  -- whole bar, not the remainder of a streak that no longer counts.
  v_days := CASE
              WHEN NOT v_alive THEN v_week.min_streak
              ELSE GREATEST(0, v_week.min_streak - v_streak)
            END;

  v_cooldown := public.campaign_is_in_cooldown(v_user, v_week.starts_on, v_week.cooldown_weeks);
  v_cd_until := public.campaign_cooldown_until(v_user, v_week.cooldown_weeks);

  SELECT cw.amount, cw.prize_tier, w.week_number
    INTO v_last_win
  FROM public.campaign_winners cw
  JOIN public.campaign_weeks   w ON w.id = cw.week_id
  WHERE cw.user_id = v_user AND cw.payout_status <> 'cancelled'
  ORDER BY w.starts_on DESC
  LIMIT 1;

  v_blocked := CASE
                 WHEN v_profile.is_banned IS TRUE THEN 'banned'
                 WHEN v_cooldown                  THEN 'cooldown'
                 WHEN NOT v_qualifies             THEN 'plan'
                 WHEN v_days > 0                  THEN 'streak'
                 ELSE NULL
               END;

  -- Only the hash, and only once it is committed. Publishing the commitment
  -- before the draw is the entire point of committing to it; publishing the
  -- seed early would let it be swapped once the pool is visible.
  SELECT d.seed_hash INTO v_seed_hash
  FROM public.campaign_draws d WHERE d.week_id = v_week.id;

  RETURN jsonb_build_object(
    'campaign', jsonb_build_object(
      'active',            v_week.status <> 'cancelled',
      'week_number',       v_week.week_number,
      'weeks_total',       v_weeks_total,
      'week_starts_on',    v_week.starts_on,
      'week_ends_on',      v_week.ends_on,
      'days_left_in_week', GREATEST(0, v_week.ends_on - v_today),
      'min_streak',        v_week.min_streak,
      'ends_on', (SELECT MAX(ends_on) FROM public.campaign_weeks WHERE status <> 'cancelled')
    ),
    'streak', jsonb_build_object(
      'current',         v_streak,
      'last_date',       v_profile.streak_last_date,
      'alive',           v_alive,
      'studied_today',   v_profile.streak_last_date = v_today,
      'qualifies',       v_alive AND v_days = 0,
      'days_to_qualify', v_days
    ),
    'plan', jsonb_build_object(
      'plan',          v_profile.plan,
      'plan_source',   v_source,
      'billing_cycle', v_profile.billing_cycle,
      'qualifies',     v_qualifies
    ),
    'entry', jsonb_build_object(
      'eligible',       v_blocked IS NULL,
      'blocked_reason', v_blocked
    ),
    'cooldown', jsonb_build_object(
      'active',          v_cooldown,
      'until_date',      v_cd_until,
      'weeks',           v_week.cooldown_weeks,
      'last_won_week',   v_last_win.week_number,
      'last_won_amount', v_last_win.amount,
      'last_won_tier',   v_last_win.prize_tier
    ),
    'prizes', jsonb_build_object(
      'currency',       v_week.currency,
      'top_amount',     v_week.top_prize_amount,
      'draw_amount',    v_week.draw_prize_amount,
      'draw_count',     v_week.draw_prize_count,
      'draw_pool_size', v_week.draw_pool_size
    ),
    'draw', jsonb_build_object(
      'algorithm', 'md5-order-v1',
      'seed_hash', v_seed_hash
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.my_campaign_status(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_campaign_status(TEXT) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 10. Snapshotting — freezing a week's entries
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.campaign_snapshot_week(
  p_week_id UUID,
  p_force   BOOLEAN DEFAULT FALSE
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_week  public.campaign_weeks;
  v_count INT;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_week FROM public.campaign_weeks WHERE id = p_week_id FOR UPDATE;
  IF v_week.id IS NULL THEN
    RAISE EXCEPTION 'No such campaign week.' USING ERRCODE = 'X0002';
  END IF;

  IF v_week.status = 'cancelled' THEN
    RAISE EXCEPTION 'Week % was cancelled.', v_week.week_number USING ERRCODE = 'X0002';
  END IF;

  -- p_force deliberately does not override this. Re-freezing the entry set
  -- after a draw would change who was in the pool the winners came out of,
  -- which is the one edit that would make the ledger a lie.
  IF v_week.status IN ('drawn', 'paid') THEN
    RAISE EXCEPTION 'Week % has already been drawn; its entries are final.', v_week.week_number
      USING ERRCODE = 'X0002';
  END IF;

  -- Idempotence: a cron that retries must not produce a second snapshot.
  IF v_week.entries_frozen_at IS NOT NULL AND NOT p_force THEN
    RETURN COALESCE(v_week.entry_count, 0);
  END IF;

  INSERT INTO public.campaign_entries (
    week_id, user_id, display_name, username, email, phone,
    plan, plan_status, plan_source, billing_cycle, current_period_end,
    streak, streak_last_date, studied_today, freeze_active,
    active_days_7d, quizzes_7d, xp, eligible, exclusion_reason
  )
  SELECT
    v_week.id, e.user_id, e.display_name, e.username, e.email, e.phone,
    e.plan, e.plan_status, e.plan_source, e.billing_cycle, e.current_period_end,
    e.streak, e.streak_last_date, e.studied_today, e.freeze_active,
    e.active_days_7d, e.quizzes_7d, e.xp,
    -- Decision 7: record the exclusion, don't filter it away.
    NOT public.campaign_is_in_cooldown(e.user_id, v_week.starts_on, v_week.cooldown_weeks),
    CASE WHEN public.campaign_is_in_cooldown(e.user_id, v_week.starts_on, v_week.cooldown_weeks)
         THEN 'cooldown' END
  FROM public.campaign_eligible_users(v_week.min_streak, v_week.plan_sources, FALSE) e
  ON CONFLICT (week_id, user_id) DO NOTHING;

  SELECT COUNT(*)::INT INTO v_count
  FROM public.campaign_entries WHERE week_id = v_week.id AND eligible;

  UPDATE public.campaign_weeks
     SET entries_frozen_at = NOW(),
         entry_count       = v_count,
         status            = 'locked',
         updated_at        = NOW()
   WHERE id = v_week.id;

  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_snapshot_week(UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_snapshot_week(UUID, BOOLEAN) TO authenticated, service_role;


-- The cron entrypoint: closes the week that ended yesterday.
CREATE OR REPLACE FUNCTION public.campaign_close_week()
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_week public.campaign_weeks;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_week
  FROM public.campaign_weeks
  WHERE ends_on = CURRENT_DATE - 1 AND status NOT IN ('cancelled', 'drawn', 'paid')
  LIMIT 1;

  IF v_week.id IS NULL THEN
    RETURN 0;
  END IF;

  RETURN public.campaign_snapshot_week(v_week.id);
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_close_week() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_close_week() TO service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 11. The draw
-- ═══════════════════════════════════════════════════════════════════════════

-- Mint and commit a seed. Publishing seed_hash now and the seed after the draw
-- is what stops the seed being chosen once the pool is known.
--
-- pgcrypto is not installed in this project, so the seed is two UUIDs and the
-- commitment is core md5(). md5 preimage resistance is what this needs — the
-- property being relied on is "the operator cannot find a different seed that
-- hashes the same", not collision resistance against an adversary who picks
-- both sides.
CREATE OR REPLACE FUNCTION public.campaign_commit_draw_seed(
  p_week_id UUID,
  p_seed    TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_seed TEXT;
  v_hash TEXT;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT d.seed_hash INTO v_hash FROM public.campaign_draws d WHERE d.week_id = p_week_id;
  IF v_hash IS NOT NULL THEN
    -- Never overwrite a commitment; that is the one move the scheme forbids.
    RETURN v_hash;
  END IF;

  v_seed := COALESCE(
    NULLIF(p_seed, ''),
    replace(gen_random_uuid()::TEXT, '-', '') || replace(gen_random_uuid()::TEXT, '-', '')
  );
  v_hash := md5(v_seed);

  INSERT INTO public.campaign_draws (week_id, seed, seed_hash)
  VALUES (p_week_id, v_seed, v_hash)
  ON CONFLICT (week_id) DO NOTHING;

  RETURN v_hash;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_commit_draw_seed(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_commit_draw_seed(UUID, TEXT) TO authenticated, service_role;


-- The ranked quiz-taker pool for a week: eligible entrants who actually
-- completed that week's competition, best score first.
--
-- Ties break on total answering time, then submission time, then user_id. A
-- ₦6,000 prize decided by whichever row Postgres happened to return first is
-- not a decision anyone can defend.
CREATE OR REPLACE FUNCTION public.campaign_draw_pool(p_week_id UUID)
RETURNS TABLE (
  user_id      UUID,
  display_name TEXT,
  email        TEXT,
  score        NUMERIC,
  time_ms      BIGINT,
  submitted_at TIMESTAMPTZ,
  pool_rank    INT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_week public.campaign_weeks;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_week FROM public.campaign_weeks WHERE id = p_week_id;
  IF v_week.id IS NULL THEN
    RAISE EXCEPTION 'No such campaign week.' USING ERRCODE = 'X0002';
  END IF;

  IF v_week.competition_id IS NULL THEN
    RAISE EXCEPTION 'Week % has no competition attached; there is no score to rank.',
      v_week.week_number USING ERRCODE = 'X0002';
  END IF;

  RETURN QUERY
  SELECT e.user_id,
         e.display_name,
         e.email,
         ca.score::NUMERIC,
         public.campaign_attempt_time_ms(ca.answers),
         ca.submitted_at,
         (ROW_NUMBER() OVER (
            ORDER BY ca.score DESC,
                     public.campaign_attempt_time_ms(ca.answers) ASC,
                     ca.submitted_at ASC,
                     e.user_id ASC
          ))::INT
  FROM public.campaign_entries e
  JOIN public.competition_attempts ca
    ON ca.user_id = e.user_id
   AND ca.competition_id = v_week.competition_id
   AND ca.is_complete = TRUE
  WHERE e.week_id = p_week_id
    AND e.eligible;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_draw_pool(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_draw_pool(UUID) TO authenticated, service_role;


-- Record the top-score winner. Separate from the draw because it is a
-- different kind of claim: this one is earned, not sampled.
CREATE OR REPLACE FUNCTION public.campaign_record_top_score(p_week_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_week   public.campaign_weeks;
  v_top    RECORD;
  v_entry  public.campaign_entries;
  v_id     UUID;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_week FROM public.campaign_weeks WHERE id = p_week_id FOR UPDATE;
  IF v_week.id IS NULL THEN
    RAISE EXCEPTION 'No such campaign week.' USING ERRCODE = 'X0002';
  END IF;

  SELECT id INTO v_id FROM public.campaign_winners
  WHERE week_id = p_week_id AND prize_tier = 'top_score';
  IF v_id IS NOT NULL THEN
    RETURN v_id;  -- Idempotent.
  END IF;

  SELECT * INTO v_top FROM public.campaign_draw_pool(p_week_id) WHERE pool_rank = 1;
  IF v_top.user_id IS NULL THEN
    RAISE EXCEPTION 'Nobody completed week %''s quiz; there is no top score.',
      v_week.week_number USING ERRCODE = 'X0002';
  END IF;

  SELECT * INTO v_entry FROM public.campaign_entries
  WHERE week_id = p_week_id AND user_id = v_top.user_id;

  INSERT INTO public.campaign_winners (
    week_id, entry_id, user_id, payee_name, payee_email, payee_phone,
    prize_tier, amount, currency, selection_method, score, score_rank, reason
  ) VALUES (
    p_week_id, v_entry.id, v_top.user_id, v_entry.display_name, v_entry.email,
    v_entry.phone, 'top_score', v_week.top_prize_amount, v_week.currency,
    'top_score', v_top.score, 1,
    format('Top score in week %s (%s points)', v_week.week_number, v_top.score)
  )
  RETURNING id INTO v_id;

  INSERT INTO public.campaign_payout_events (
    winner_id, week_id, user_id, payee_email, from_status, to_status,
    amount, currency, provider, reason, actor_id
  ) VALUES (
    v_id, p_week_id, v_top.user_id, v_entry.email, NULL, 'pending',
    v_week.top_prize_amount, v_week.currency, 'manual',
    'Top-score prize recorded', auth.uid()
  );

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_record_top_score(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_record_top_score(UUID) TO authenticated, service_role;


-- Run the draw. Idempotent: a second call returns the winners the first call
-- produced, and writes nothing.
CREATE OR REPLACE FUNCTION public.campaign_execute_draw(p_week_id UUID)
RETURNS SETOF public.campaign_winners
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_week  public.campaign_weeks;
  v_draw  public.campaign_draws;
  v_pool  UUID[];
  v_row   RECORD;
  v_entry public.campaign_entries;
  v_rank  INT := 0;
  v_id    UUID;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_week FROM public.campaign_weeks WHERE id = p_week_id FOR UPDATE;
  IF v_week.id IS NULL THEN
    RAISE EXCEPTION 'No such campaign week.' USING ERRCODE = 'X0002';
  END IF;

  IF v_week.entries_frozen_at IS NULL THEN
    RAISE EXCEPTION 'Week % has no frozen entry set; snapshot it first.', v_week.week_number
      USING ERRCODE = 'X0002';
  END IF;

  PERFORM public.campaign_commit_draw_seed(p_week_id);
  SELECT * INTO v_draw FROM public.campaign_draws WHERE week_id = p_week_id FOR UPDATE;

  -- Decision 6: a second draw is the failure that pays twice.
  IF v_draw.executed_at IS NOT NULL THEN
    RETURN QUERY
      SELECT * FROM public.campaign_winners
      WHERE week_id = p_week_id AND prize_tier = 'draw'
      ORDER BY draw_rank;
    RETURN;
  END IF;

  -- The pool is the top N quiz-takers, minus whoever already took the top
  -- prize: one person cannot hold two prizes in the same week.
  SELECT ARRAY(
    SELECT dp.user_id FROM public.campaign_draw_pool(p_week_id) dp
    WHERE dp.user_id NOT IN (
      SELECT cw.user_id FROM public.campaign_winners cw
      WHERE cw.week_id = p_week_id AND cw.user_id IS NOT NULL
    )
    ORDER BY dp.pool_rank
    LIMIT v_week.draw_pool_size
  ) INTO v_pool;

  IF COALESCE(array_length(v_pool, 1), 0) = 0 THEN
    RAISE EXCEPTION 'Week % has an empty draw pool.', v_week.week_number
      USING ERRCODE = 'X0002';
  END IF;

  -- Freeze the pool before picking from it, so verification never has to
  -- re-derive a leaderboard that has moved since.
  UPDATE public.campaign_draws
     SET pool_user_ids = v_pool,
         pool_size     = COALESCE(array_length(v_pool, 1), 0)
   WHERE week_id = p_week_id;

  FOR v_row IN
    SELECT u AS user_id
    FROM unnest(v_pool) AS u
    ORDER BY public.campaign_draw_token(v_draw.seed, u) ASC, u ASC
    LIMIT v_week.draw_prize_count
  LOOP
    v_rank := v_rank + 1;
    -- RETURNING writes nothing when ON CONFLICT DO NOTHING fires, so v_id
    -- would otherwise still hold the previous winner's id and this iteration
    -- would log a payout event against the wrong person.
    v_id := NULL;

    SELECT * INTO v_entry FROM public.campaign_entries
    WHERE week_id = p_week_id AND user_id = v_row.user_id;

    INSERT INTO public.campaign_winners (
      week_id, entry_id, user_id, payee_name, payee_email, payee_phone,
      prize_tier, amount, currency, selection_method, draw_rank, reason
    ) VALUES (
      p_week_id, v_entry.id, v_row.user_id, v_entry.display_name, v_entry.email,
      v_entry.phone, 'draw', v_week.draw_prize_amount, v_week.currency,
      'seeded_draw', v_rank,
      format('Drawn %s of %s from the top %s of week %s (md5-order-v1, seed hash %s)',
             v_rank, v_week.draw_prize_count, COALESCE(array_length(v_pool, 1), 0),
             v_week.week_number, v_draw.seed_hash)
    )
    ON CONFLICT (week_id, user_id) DO NOTHING
    RETURNING id INTO v_id;

    IF v_id IS NOT NULL THEN
      INSERT INTO public.campaign_payout_events (
        winner_id, week_id, user_id, payee_email, from_status, to_status,
        amount, currency, provider, reason, actor_id, metadata
      ) VALUES (
        v_id, p_week_id, v_row.user_id, v_entry.email, NULL, 'pending',
        v_week.draw_prize_amount, v_week.currency, 'manual',
        'Draw prize recorded', auth.uid(),
        jsonb_build_object('draw_rank', v_rank, 'seed_hash', v_draw.seed_hash)
      );
    END IF;
  END LOOP;

  UPDATE public.campaign_draws
     SET executed_at   = NOW(),
         executed_by   = auth.uid(),
         winners_count = v_rank
   WHERE week_id = p_week_id;

  UPDATE public.campaign_weeks
     SET status = 'drawn', drawn_at = NOW(), updated_at = NOW()
   WHERE id = p_week_id;

  INSERT INTO public.admin_audit_log (admin_id, action, metadata)
  VALUES (auth.uid(), 'campaign_draw_executed',
          jsonb_build_object('week_id', p_week_id, 'week_number', v_week.week_number,
                             'seed_hash', v_draw.seed_hash, 'winners', v_rank));

  RETURN QUERY
    SELECT * FROM public.campaign_winners
    WHERE week_id = p_week_id AND prize_tier = 'draw'
    ORDER BY draw_rank;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_execute_draw(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_execute_draw(UUID) TO authenticated, service_role;


-- Recompute the draw from the recorded seed and the recorded pool, and report
-- whether it agrees with the ledger. This is the query to run when someone
-- asks whether the draw was fair.
CREATE OR REPLACE FUNCTION public.campaign_verify_draw(p_week_id UUID)
RETURNS TABLE (
  user_id        UUID,
  draw_token     TEXT,
  token_rank     INT,
  picked         BOOLEAN,
  in_ledger      BOOLEAN,
  matches_ledger BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_draw public.campaign_draws;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  SELECT * INTO v_draw FROM public.campaign_draws WHERE week_id = p_week_id;
  IF v_draw.id IS NULL OR v_draw.executed_at IS NULL THEN
    RAISE EXCEPTION 'Week has no executed draw to verify.' USING ERRCODE = 'X0002';
  END IF;

  RETURN QUERY
  WITH ordered AS (
    SELECT u AS uid,
           public.campaign_draw_token(v_draw.seed, u) AS token,
           (ROW_NUMBER() OVER (
              ORDER BY public.campaign_draw_token(v_draw.seed, u) ASC, u ASC
            ))::INT AS trank
    FROM unnest(v_draw.pool_user_ids) AS u
  ),
  ledger AS (
    SELECT cw.user_id AS uid FROM public.campaign_winners cw
    WHERE cw.week_id = p_week_id AND cw.prize_tier = 'draw'
  )
  SELECT o.uid,
         o.token,
         o.trank,
         (o.trank <= v_draw.winners_count)                          AS picked,
         (l.uid IS NOT NULL)                                        AS in_ledger,
         ((o.trank <= v_draw.winners_count) = (l.uid IS NOT NULL))  AS matches_ledger
  FROM ordered o
  LEFT JOIN ledger l ON l.uid = o.uid
  ORDER BY o.trank;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_verify_draw(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_verify_draw(UUID) TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 12. Payouts
-- ═══════════════════════════════════════════════════════════════════════════
--
-- The only write path for payout state. Every transition appends an event; a
-- reversal appends a negative one and leaves the original standing, because a
-- ledger you can quietly edit answers no questions later.

CREATE OR REPLACE FUNCTION public.campaign_mark_payout(
  p_winner_id UUID,
  p_status    TEXT,
  p_reference TEXT    DEFAULT NULL,
  p_amount    NUMERIC DEFAULT NULL,
  p_note      TEXT    DEFAULT NULL
)
RETURNS public.campaign_winners
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_winner public.campaign_winners;
  v_from   TEXT;
  v_email  TEXT;
  v_amount NUMERIC;
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  IF p_status NOT IN ('pending','processing','paid','failed','reversed','cancelled') THEN
    RAISE EXCEPTION 'Unknown payout status %.', p_status USING ERRCODE = 'X0002';
  END IF;

  SELECT * INTO v_winner FROM public.campaign_winners WHERE id = p_winner_id FOR UPDATE;
  IF v_winner.id IS NULL THEN
    RAISE EXCEPTION 'No such winner.' USING ERRCODE = 'X0002';
  END IF;

  v_from  := v_winner.payout_status;
  v_email := v_winner.payee_email;

  IF v_from = p_status AND p_reference IS NOT DISTINCT FROM v_winner.payout_reference THEN
    RETURN v_winner;  -- Idempotent: nothing changed, so nothing is recorded.
  END IF;

  UPDATE public.campaign_winners
     SET payout_status    = p_status,
         payout_reference = COALESCE(p_reference, payout_reference),
         payout_amount    = COALESCE(p_amount, payout_amount),
         paid_at          = CASE WHEN p_status = 'paid' THEN NOW() ELSE paid_at END,
         paid_by          = CASE WHEN p_status = 'paid' THEN auth.uid() ELSE paid_by END,
         paid_by_email    = CASE WHEN p_status = 'paid'
                                 THEN (SELECT email FROM public.profiles WHERE id = auth.uid())
                                 ELSE paid_by_email END,
         failure_reason   = CASE WHEN p_status IN ('failed','reversed','cancelled')
                                 THEN COALESCE(p_note, failure_reason) ELSE failure_reason END,
         updated_at       = NOW()
   WHERE id = p_winner_id
   RETURNING * INTO v_winner;

  -- A reversal is recorded as money going the other way, never as a deletion.
  v_amount := COALESCE(p_amount, v_winner.amount);
  IF p_status = 'reversed' THEN
    v_amount := -ABS(v_amount);
  END IF;

  INSERT INTO public.campaign_payout_events (
    winner_id, week_id, user_id, payee_email, from_status, to_status,
    amount, currency, provider, reference, reason, actor_id, actor_email
  ) VALUES (
    v_winner.id, v_winner.week_id, v_winner.user_id, v_email, v_from, p_status,
    v_amount, v_winner.currency, v_winner.payout_provider, p_reference,
    COALESCE(p_note, format('Payout marked %s', p_status)), auth.uid(),
    (SELECT email FROM public.profiles WHERE id = auth.uid())
  );

  INSERT INTO public.admin_audit_log (admin_id, action, target_user_id, target_email, metadata)
  VALUES (auth.uid(), 'campaign_payout_marked', v_winner.user_id, v_email,
          jsonb_build_object('winner_id', v_winner.id, 'from', v_from, 'to', p_status,
                             'reference', p_reference, 'amount', v_amount));

  -- A week is paid once nothing on it is still outstanding.
  UPDATE public.campaign_weeks w
     SET status = 'paid', updated_at = NOW()
   WHERE w.id = v_winner.week_id
     AND w.status = 'drawn'
     AND NOT EXISTS (
       SELECT 1 FROM public.campaign_winners cw
       WHERE cw.week_id = w.id
         AND cw.payout_status NOT IN ('paid', 'cancelled')
     );

  RETURN v_winner;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_mark_payout(UUID, TEXT, TEXT, NUMERIC, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_mark_payout(UUID, TEXT, TEXT, NUMERIC, TEXT)
  TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 13. Admin readers
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.campaign_week_entries(
  p_week_id UUID,
  p_limit   INT DEFAULT 500
)
RETURNS SETOF public.campaign_entries
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  RETURN QUERY
    SELECT * FROM public.campaign_entries
    WHERE week_id = p_week_id
    ORDER BY eligible DESC, streak DESC, xp DESC
    LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 500), 5000));
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_week_entries(UUID, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_week_entries(UUID, INT) TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.campaign_week_winners(p_week_id UUID DEFAULT NULL)
RETURNS SETOF public.campaign_winners
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  RETURN QUERY
    SELECT cw.* FROM public.campaign_winners cw
    JOIN public.campaign_weeks w ON w.id = cw.week_id
    WHERE p_week_id IS NULL OR cw.week_id = p_week_id
    ORDER BY w.starts_on DESC, cw.prize_tier, cw.draw_rank NULLS FIRST;
END;
$$;

REVOKE ALL ON FUNCTION public.campaign_week_winners(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.campaign_week_winners(UUID) TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.admin_campaign_ledger_stats()
RETURNS TABLE (
  weeks_total     BIGINT,
  weeks_drawn     BIGINT,
  weeks_paid      BIGINT,
  winners_total   BIGINT,
  payouts_pending BIGINT,
  amount_paid     NUMERIC,
  amount_pending  NUMERIC
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.is_service_context()) THEN
    RAISE EXCEPTION 'Admin access required.' USING ERRCODE = 'X0001';
  END IF;

  RETURN QUERY
  SELECT
    (SELECT COUNT(*) FROM public.campaign_weeks WHERE status <> 'cancelled'),
    (SELECT COUNT(*) FROM public.campaign_weeks WHERE status IN ('drawn','paid')),
    (SELECT COUNT(*) FROM public.campaign_weeks WHERE status = 'paid'),
    (SELECT COUNT(*) FROM public.campaign_winners),
    (SELECT COUNT(*) FROM public.campaign_winners WHERE payout_status IN ('pending','processing')),
    (SELECT COALESCE(SUM(COALESCE(payout_amount, amount)), 0)
       FROM public.campaign_winners WHERE payout_status = 'paid'),
    (SELECT COALESCE(SUM(amount), 0)
       FROM public.campaign_winners WHERE payout_status IN ('pending','processing'));
END;
$$;

REVOKE ALL ON FUNCTION public.admin_campaign_ledger_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_campaign_ledger_stats() TO authenticated, service_role;


-- ═══════════════════════════════════════════════════════════════════════════
-- 14. Schedules
-- ═══════════════════════════════════════════════════════════════════════════

-- Monday 00:05 UTC (01:05 WAT), closing the week that ended on Sunday.
--
-- The time is not arbitrary. Every 092 reader requires streak_last_date >=
-- CURRENT_DATE - 1, so at 00:05 on Monday a user whose last study was Sunday
-- still reads as live. Run this any later in the day and Sunday's studiers
-- start dropping off the list they earned.
SELECT cron.unschedule('campaign-close-week')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'campaign-close-week');

SELECT cron.schedule(
  'campaign-close-week',
  '5 0 * * 1',
  $$ SELECT public.campaign_close_week(); $$
);

-- Day-6 nudge, 17:00 UTC (18:00 WAT) — an hour before send-streak-reminders,
-- so nobody receives two pushes in the same minute.
SELECT cron.unschedule('send-campaign-reminders')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'send-campaign-reminders');

SELECT cron.schedule(
  'send-campaign-reminders',
  '0 17 * * *',
  $$ SELECT public.call_edge_function('send-campaign-reminders', '{}'::jsonb); $$
);
