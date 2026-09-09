import { createAdminClient } from "@/lib/supabase/server";
import type {
  Profile,
  Referral,
  ReferralLeader,
  ReferralStats,
} from "@/types/database";
import ReferralsClient from "./ReferralsClient";

const EMPTY_STATS: ReferralStats = {
  total: 0,
  pending: 0,
  qualified: 0,
  rewarded: 0,
  voided: 0,
  last_7_days: 0,
  days_granted: 0,
  active_bonuses: 0,
};

async function getReferrals() {
  const supabase = createAdminClient();

  const [{ data: rows }, { data: statsRows }, { data: leaderRows }] = await Promise.all([
    supabase
      .from("referrals")
      // Both sides are embedded by explicit FK name: referrals has two foreign
      // keys onto profiles, so an unqualified profiles(...) embed is ambiguous
      // and PostgREST rejects it.
      .select(
        "*, referrer:profiles!referrals_referrer_id_fkey(display_name,email), " +
          "referee:profiles!referrals_referee_id_fkey(display_name,email)"
      )
      .order("created_at", { ascending: false })
      .limit(500),
    supabase.rpc("admin_referral_stats"),
    supabase.rpc("admin_referral_leaderboard", { p_limit: 10 }),
  ]);

  // Both RPCs return single-row / multi-row tables.
  const stats = (Array.isArray(statsRows) ? statsRows[0] : statsRows) as
    | ReferralStats
    | undefined;

  return {
    referrals: (rows ?? []) as ReferralRow[],
    stats: stats ?? EMPTY_STATS,
    leaders: (leaderRows ?? []) as ReferralLeader[],
  };
}

export type ReferralParty = Pick<Profile, "display_name"> & { email: string | null };

export interface ReferralRow extends Referral {
  referrer: ReferralParty | null;
  referee: ReferralParty | null;
}

export default async function ReferralsPage() {
  const { referrals, stats, leaders } = await getReferrals();
  return (
    <ReferralsClient initialReferrals={referrals} stats={stats} leaders={leaders} />
  );
}
