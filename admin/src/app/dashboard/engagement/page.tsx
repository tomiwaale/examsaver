import { createAdminClient } from "@/lib/supabase/server";
import { subDays } from "date-fns";
import EngagementClient from "./EngagementClient";

async function getEngagementData() {
  const supabase = createAdminClient();
  const since = subDays(new Date(), 30).toISOString();

  const [
    { data: sessions },
    { data: featureEvents },
    { data: profiles },
  ] = await Promise.all([
    supabase
      .from("app_sessions")
      .select("user_id, duration_seconds, started_at")
      .not("ended_at", "is", null)
      .gte("started_at", since),
    supabase
      .from("feature_events")
      .select("user_id, feature")
      .gte("visited_at", since),
    supabase
      .from("profiles")
      .select("id, display_name, avatar_url"),
  ]);

  // ── Feature breakdown (global) ──────────────────────────────────────────────
  const featureCount: Record<string, number> = {};
  featureEvents?.forEach((e) => {
    featureCount[e.feature] = (featureCount[e.feature] ?? 0) + 1;
  });
  const featureBreakdown = Object.entries(featureCount)
    .map(([name, count]) => ({ name, count }))
    .sort((a, b) => b.count - a.count);

  // ── Per-user aggregations ───────────────────────────────────────────────────
  type UserAgg = {
    totalSeconds: number;
    sessionCount: number;
    features: Record<string, number>;
  };
  const userMap: Record<string, UserAgg> = {};

  sessions?.forEach((s) => {
    if (!userMap[s.user_id])
      userMap[s.user_id] = { totalSeconds: 0, sessionCount: 0, features: {} };
    userMap[s.user_id].totalSeconds += s.duration_seconds ?? 0;
    userMap[s.user_id].sessionCount += 1;
  });

  featureEvents?.forEach((e) => {
    if (!userMap[e.user_id])
      userMap[e.user_id] = { totalSeconds: 0, sessionCount: 0, features: {} };
    userMap[e.user_id].features[e.feature] =
      (userMap[e.user_id].features[e.feature] ?? 0) + 1;
  });

  const profileMap: Record<string, { display_name: string; avatar_url: string | null }> = {};
  profiles?.forEach((p) => {
    profileMap[p.id] = { display_name: p.display_name, avatar_url: p.avatar_url };
  });

  const userStats = Object.entries(userMap)
    .map(([userId, agg]) => {
      const profile = profileMap[userId];
      const topFeature =
        Object.entries(agg.features).sort((a, b) => b[1] - a[1])[0]?.[0] ?? null;
      return {
        userId,
        displayName: profile?.display_name ?? "Unknown",
        avatarUrl: profile?.avatar_url ?? null,
        totalSeconds: agg.totalSeconds,
        sessionCount: agg.sessionCount,
        avgSessionSeconds:
          agg.sessionCount > 0
            ? Math.round(agg.totalSeconds / agg.sessionCount)
            : 0,
        topFeature,
      };
    })
    .sort((a, b) => b.totalSeconds - a.totalSeconds)
    .slice(0, 100);

  // ── Totals ──────────────────────────────────────────────────────────────────
  const totalSessions = sessions?.length ?? 0;
  const totalSeconds =
    sessions?.reduce((sum, s) => sum + (s.duration_seconds ?? 0), 0) ?? 0;
  const avgSessionSeconds =
    totalSessions > 0 ? Math.round(totalSeconds / totalSessions) : 0;
  const activeUsers = new Set(sessions?.map((s) => s.user_id)).size;
  const topFeature = featureBreakdown[0]?.name ?? "—";

  return {
    featureBreakdown,
    userStats,
    totals: { totalSessions, totalSeconds, avgSessionSeconds, activeUsers, topFeature },
  };
}

export default async function EngagementPage() {
  const data = await getEngagementData();
  return <EngagementClient data={data} />;
}
