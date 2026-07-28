import { createAdminClient } from "@/lib/supabase/server";
import GenerationClient from "./GenerationClient";
import type { PeriodStat, BucketPoint, TypeStat, BankStat } from "./types";

export const dynamic = "force-dynamic";

const EMPTY_PERIOD: Omit<PeriodStat, "period"> = {
  questions: 0,
  flashcards: 0,
  summaries: 0,
  calls: 0,
  tokens: 0,
  cost_usd: 0,
  errors: 0,
};

/** Numerics come back from PostgREST as strings — coerce before arithmetic. */
function num(value: unknown): number {
  const n = typeof value === "number" ? value : parseFloat(String(value ?? 0));
  return Number.isFinite(n) ? n : 0;
}

async function getGenerationData() {
  const supabase = createAdminClient();

  const [statsRes, dailyRes, monthlyRes, breakdownRes, bankRes] = await Promise.all([
    supabase.rpc("generation_stats"),
    supabase.rpc("generation_timeseries", { p_bucket: "day", p_buckets: 30 }),
    supabase.rpc("generation_timeseries", { p_bucket: "month", p_buckets: 12 }),
    supabase.rpc("generation_breakdown", { p_days: 30 }),
    supabase.rpc("question_bank_stats"),
  ]);

  // The RPCs ship with migration 055 — surface a clear message if it hasn't run
  const migrationError =
    statsRes.error?.message?.includes("generation_stats") ||
    statsRes.error?.code === "PGRST202"
      ? "Migration 055 has not been applied to this database yet."
      : statsRes.error?.message ?? null;

  const rows: PeriodStat[] = (statsRes.data ?? []).map((r: Record<string, unknown>) => ({
    period: String(r.period),
    questions: num(r.questions),
    flashcards: num(r.flashcards),
    summaries: num(r.summaries),
    calls: num(r.calls),
    tokens: num(r.tokens),
    cost_usd: num(r.cost_usd),
    errors: num(r.errors),
  }));

  const byPeriod = (name: string): PeriodStat =>
    rows.find((r) => r.period === name) ?? { period: name, ...EMPTY_PERIOD };

  const mapSeries = (data: unknown): BucketPoint[] =>
    ((data ?? []) as Record<string, unknown>[]).map((r) => ({
      bucket: String(r.bucket),
      questions: num(r.questions),
      flashcards: num(r.flashcards),
      summaries: num(r.summaries),
      calls: num(r.calls),
      tokens: num(r.tokens),
      cost_usd: num(r.cost_usd),
    }));

  // question_bank_stats returns exactly one row (migration 056)
  const bankRow = (bankRes.data ?? [])[0] as Record<string, unknown> | undefined;
  const bank: BankStat | null = bankRow
    ? {
        total_questions: num(bankRow.total_questions),
        shared_questions: num(bankRow.shared_questions),
        distinct_topics: num(bankRow.distinct_topics),
        distinct_subjects: num(bankRow.distinct_subjects),
        contributors: num(bankRow.contributors),
        total_served: num(bankRow.total_served),
        added_today: num(bankRow.added_today),
        added_week: num(bankRow.added_week),
      }
    : null;

  return {
    error: migrationError,
    bank,
    periods: {
      today: byPeriod("today"),
      week: byPeriod("week"),
      month: byPeriod("month"),
      year: byPeriod("year"),
      allTime: byPeriod("all_time"),
    },
    daily: mapSeries(dailyRes.data),
    monthly: mapSeries(monthlyRes.data),
    breakdown: ((breakdownRes.data ?? []) as Record<string, unknown>[]).map((r) => ({
      action_type: String(r.action_type),
      items: num(r.items),
      calls: num(r.calls),
      tokens: num(r.tokens),
      cost_usd: num(r.cost_usd),
      avg_ms: num(r.avg_ms),
    })) as TypeStat[],
  };
}

export default async function GenerationPage() {
  const data = await getGenerationData();
  return <GenerationClient data={data} />;
}
