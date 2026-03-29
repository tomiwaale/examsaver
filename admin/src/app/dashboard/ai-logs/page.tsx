import { createAdminClient } from "@/lib/supabase/server";
import AiLogsClient from "./AiLogsClient";

async function getAiLogs() {
  const supabase = createAdminClient();

  const { data: logs } = await supabase
    .from("ai_logs")
    .select(
      "id, action_type, tokens_used, model, cost_usd, duration_ms, error, created_at, profiles(display_name)"
    )
    .order("created_at", { ascending: false })
    .limit(500);

  // Aggregates
  const { data: aggData } = await supabase
    .from("ai_logs")
    .select("action_type, tokens_used, cost_usd")
    .gte(
      "created_at",
      new Date(Date.now() - 30 * 24 * 60 * 60 * 1000).toISOString()
    );

  const totalTokens = aggData?.reduce((s, r) => s + (r.tokens_used ?? 0), 0) ?? 0;
  const totalCost = aggData?.reduce((s, r) => s + (r.cost_usd ?? 0), 0) ?? 0;
  const totalCalls = aggData?.length ?? 0;

  const byType: Record<string, { calls: number; tokens: number; cost: number }> = {};
  aggData?.forEach((r) => {
    const t = r.action_type ?? "unknown";
    if (!byType[t]) byType[t] = { calls: 0, tokens: 0, cost: 0 };
    byType[t].calls++;
    byType[t].tokens += r.tokens_used ?? 0;
    byType[t].cost += r.cost_usd ?? 0;
  });

  const typeBreakdown = Object.entries(byType).map(([type, stats]) => ({
    type,
    ...stats,
  }));

  return {
    logs: logs ?? [],
    aggregates: { totalTokens, totalCost, totalCalls },
    typeBreakdown,
  };
}

export default async function AiLogsPage() {
  const data = await getAiLogs();
  return <AiLogsClient data={data} />;
}
