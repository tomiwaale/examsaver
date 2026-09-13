import { createAdminClient } from "@/lib/supabase/server";
import type {
  CampaignEligibilityStats,
  CampaignEligibleUser,
  CampaignTarget,
} from "@/types/database";
import CampaignClient from "./CampaignClient";

/** The weekly quiz asks for seven consecutive days. Overridable via ?streak= so
 *  the bar can be modelled before it is announced — dropping it to 5 or raising
 *  it to 10 re-runs every pool below against the same live data. */
const DEFAULT_MIN_STREAK = 7;

const EMPTY_STATS: CampaignEligibilityStats = {
  eligible: 0,
  eligible_at_risk: 0,
  paying_subscribers: 0,
  weekly_subscribers: 0,
  upgrade_pool: 0,
  almost_pool: 0,
  reengage_pool: 0,
  trial_pool: 0,
  comped_pool: 0,
  bonus_pool: 0,
};

function parseMinStreak(raw: string | string[] | undefined): number {
  const n = Number(Array.isArray(raw) ? raw[0] : raw);
  if (!Number.isFinite(n)) return DEFAULT_MIN_STREAK;
  return Math.min(30, Math.max(1, Math.trunc(n)));
}

async function getCampaignData(minStreak: number) {
  const supabase = createAdminClient();

  const [
    { data: eligible, error: eligibleError },
    { data: nearMiss },
    { data: statsRows },
    { data: upgrade },
    { data: almost },
    { data: reengage },
  ] = await Promise.all([
    // The entry list. 'paid' only — a trial runs exactly as long as the streak
    // requirement, so without this someone could qualify and win before their
    // first charge ever lands.
    supabase.rpc("campaign_eligible_users", {
      p_min_streak: minStreak,
      p_sources: ["paid"],
      // Past winners sitting out their two weeks stay on the list, flagged.
      // Same reasoning as the line below: an exclusion with money behind it
      // should be a decision you can see, not a row that quietly isn't there.
      p_exclude_cooldown: false,
    }),
    // Same streak bar, everyone else: shown so an exclusion is a decision you
    // can see and override, not a silent omission.
    supabase.rpc("campaign_eligible_users", {
      p_min_streak: minStreak,
      p_sources: ["trial", "comped", "bonus"],
    }),
    supabase.rpc("campaign_eligibility_stats", { p_min_streak: minStreak }),
    supabase.rpc("campaign_conversion_targets", {
      p_min_streak: minStreak,
      p_bucket: "upgrade",
      p_limit: 200,
    }),
    supabase.rpc("campaign_conversion_targets", {
      p_min_streak: minStreak,
      p_bucket: "almost",
      p_limit: 200,
    }),
    supabase.rpc("campaign_conversion_targets", {
      p_min_streak: minStreak,
      p_bucket: "reengage",
      p_limit: 200,
    }),
  ]);

  // The RPCs land together, so one missing migration would otherwise render as
  // an empty page that looks like "nobody qualifies" — a dangerous thing to
  // believe about a payout list.
  const loadError = eligibleError?.message ?? null;
  const stats = (Array.isArray(statsRows) ? statsRows[0] : statsRows) as
    | CampaignEligibilityStats
    | undefined;

  return {
    eligible: (eligible ?? []) as CampaignEligibleUser[],
    nearMiss: (nearMiss ?? []) as CampaignEligibleUser[],
    upgrade: (upgrade ?? []) as CampaignTarget[],
    almost: (almost ?? []) as CampaignTarget[],
    reengage: (reengage ?? []) as CampaignTarget[],
    stats: stats ?? EMPTY_STATS,
    loadError,
  };
}

export default async function CampaignPage({
  searchParams,
}: {
  searchParams: Promise<{ streak?: string | string[] }>;
}) {
  const { streak } = await searchParams;
  const minStreak = parseMinStreak(streak);
  const data = await getCampaignData(minStreak);

  return <CampaignClient {...data} minStreak={minStreak} />;
}
