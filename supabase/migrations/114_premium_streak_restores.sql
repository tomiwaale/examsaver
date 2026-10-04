-- ─────────────────────────────────────────────────────────────────────────────
-- Migration 114: Premium gets 5 streak restores a month (was 2)
-- ─────────────────────────────────────────────────────────────────────────────
--
-- restore_streak() and streak_restore_status() read the allowance live from
-- subscription_plans through streak_restore_allowance() (101), so this row is
-- the whole change on the server. Restores already spent this month still
-- count: a Premium user who used 2 now has 3 left.
--
-- Premium here covers both billing cycles (weekly is billing_cycle, not a
-- separate plan id) and referral-bonus users, who resolve to 'premium'.
--
-- Mirror: _default_plan_row() in backend/app/services/plan_enforcement.py.
-- ─────────────────────────────────────────────────────────────────────────────

UPDATE public.subscription_plans
   SET streak_restores_per_month = 5
 WHERE id = 'premium';
