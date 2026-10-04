import { createAdminClient } from "@/lib/supabase/server";
import AnalyticsClient from "./AnalyticsClient";
import type { FunnelData } from "./ActivationFunnel";
import { format, subDays, eachDayOfInterval } from "date-fns";

async function getAnalyticsData() {
  const supabase = createAdminClient();
  const days = 30;
  const start = subDays(new Date(), days);

  const [
    { data: signups },
    { data: uploads },
    { data: studySets },
    { data: reviews },
    { data: funnel, error: funnelError },
  ] = await Promise.all([
    supabase
      .from("profiles")
      .select("created_at")
      .gte("created_at", start.toISOString()),
    supabase
      .from("materials")
      .select("created_at")
      .gte("created_at", start.toISOString()),
    supabase
      .from("study_sets")
      .select("created_at, type")
      .gte("created_at", start.toISOString()),
    supabase
      .from("card_review_events")
      .select("reviewed_at")
      .gte("reviewed_at", start.toISOString()),
    supabase.rpc("admin_activation_funnel", { p_days: days }),
  ]);

  // Null until migration 113 is applied — the page still renders without it.
  if (funnelError) console.error("[analytics] activation funnel:", funnelError.message);

  // Build daily buckets
  const dateRange = eachDayOfInterval({ start, end: new Date() });

  function countByDay(
    rows: Array<{ created_at?: string; reviewed_at?: string }> | null
  ) {
    const map: Record<string, number> = {};
    rows?.forEach((r) => {
      const dt = r.created_at ?? r.reviewed_at;
      if (!dt) return;
      const d = format(new Date(dt), "MMM d");
      map[d] = (map[d] ?? 0) + 1;
    });
    return map;
  }

  const signupMap = countByDay(signups);
  const uploadMap = countByDay(uploads);
  const reviewMap = countByDay(reviews);

  const dailyData = dateRange.map((d) => {
    const label = format(d, "MMM d");
    return {
      date: label,
      signups: signupMap[label] ?? 0,
      uploads: uploadMap[label] ?? 0,
      reviews: reviewMap[label] ?? 0,
    };
  });

  // Study set type breakdown
  const typeCount: Record<string, number> = {};
  studySets?.forEach((s) => {
    typeCount[s.type] = (typeCount[s.type] ?? 0) + 1;
  });
  const studySetBreakdown = Object.entries(typeCount).map(([name, value]) => ({
    name,
    value,
  }));

  // Totals
  const totalSignups = signups?.length ?? 0;
  const totalUploads = uploads?.length ?? 0;
  const totalReviews = reviews?.length ?? 0;
  const totalStudySets = studySets?.length ?? 0;

  return {
    dailyData,
    studySetBreakdown,
    totals: { totalSignups, totalUploads, totalReviews, totalStudySets },
    funnel: funnelError ? null : ((funnel as FunnelData | null) ?? null),
  };
}

export default async function AnalyticsPage() {
  const data = await getAnalyticsData();
  return <AnalyticsClient data={data} />;
}
