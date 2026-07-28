"use client";

import { useState } from "react";
import {
  AreaChart,
  Area,
  BarChart,
  Bar,
  XAxis,
  YAxis,
  Tooltip,
  Legend,
  CartesianGrid,
  ResponsiveContainer,
} from "recharts";
import {
  CalendarDays,
  CalendarRange,
  CalendarClock,
  Calendar,
  Infinity as InfinityIcon,
  AlertTriangle,
  Layers,
  Zap,
  DollarSign,
  Database,
} from "lucide-react";
import { format, parseISO } from "date-fns";
import EmptyState from "@/components/ui/EmptyState";
import { formatNumber, formatCurrency, cn } from "@/lib/utils";
import type { PeriodStat, BucketPoint, TypeStat, BankStat } from "./types";

interface Props {
  data: {
    error: string | null;
    bank: BankStat | null;
    periods: {
      today: PeriodStat;
      week: PeriodStat;
      month: PeriodStat;
      year: PeriodStat;
      allTime: PeriodStat;
    };
    daily: BucketPoint[];
    monthly: BucketPoint[];
    breakdown: TypeStat[];
  };
}

const TYPE_LABELS: Record<string, string> = {
  mcq: "MCQs",
  fill_blank: "Fill in the blank",
  flashcard: "Flashcards",
  summary: "Summaries",
  chat: "Chat",
  embed: "Embeddings",
  unknown: "Unknown",
};

export default function GenerationClient({ data }: Props) {
  const { error, bank, periods, daily, monthly, breakdown } = data;
  const [range, setRange] = useState<"daily" | "monthly">("daily");

  const series = range === "daily" ? daily : monthly;
  const hasSeriesData = series.some(
    (p) => p.questions > 0 || p.flashcards > 0 || p.summaries > 0
  );

  const cards = [
    { label: "Today", stat: periods.today, icon: CalendarDays, color: "text-emerald-500", bg: "bg-emerald-50" },
    { label: "This week", stat: periods.week, icon: CalendarRange, color: "text-sky-500", bg: "bg-sky-50" },
    { label: "This month", stat: periods.month, icon: CalendarClock, color: "text-violet-500", bg: "bg-violet-50" },
    { label: "This year", stat: periods.year, icon: Calendar, color: "text-amber-500", bg: "bg-amber-50" },
    { label: "All time", stat: periods.allTime, icon: InfinityIcon, color: "text-primary", bg: "bg-primary/10" },
  ];

  const allTime = periods.allTime;

  const axisLabel = (value: string) => {
    try {
      return format(parseISO(value), range === "daily" ? "MMM d" : "MMM yy");
    } catch {
      return value;
    }
  };

  return (
    <div className="space-y-8">
      {/* Header */}
      <div>
        <h1 className="text-2xl font-bold text-gray-900">Question Generation</h1>
        <p className="text-sm text-gray-500 mt-1">
          Questions produced by the AI generator. &ldquo;Questions&rdquo; counts MCQs and
          fill-in-the-blank items; flashcards and summaries are tracked separately.
        </p>
      </div>

      {error && (
        <div className="card flex items-start gap-3 border-amber-200 bg-amber-50">
          <AlertTriangle className="w-5 h-5 text-amber-500 flex-shrink-0 mt-0.5" />
          <div>
            <p className="text-sm font-semibold text-amber-900">Stats unavailable</p>
            <p className="text-sm text-amber-800 mt-0.5">{error}</p>
          </div>
        </div>
      )}

      {/* Period cards */}
      <div className="grid grid-cols-2 lg:grid-cols-5 gap-3 sm:gap-4">
        {cards.map(({ label, stat, icon: Icon, color, bg }) => (
          <div key={label} className="card p-4 sm:p-5">
            <div className="flex items-center justify-between">
              <p className="text-xs sm:text-sm text-gray-500 font-medium">{label}</p>
              <div className={cn("p-2 rounded-xl", bg)}>
                <Icon className={cn("w-4 h-4", color)} />
              </div>
            </div>
            <p className="text-2xl sm:text-3xl font-bold text-gray-900 mt-2">
              {formatNumber(stat.questions)}
            </p>
            <p className="text-xs text-gray-400 mt-1">
              {formatNumber(stat.flashcards)} cards · {formatNumber(stat.calls)} calls
            </p>
          </div>
        ))}
      </div>

      {/* All-time secondary metrics */}
      <div className="grid grid-cols-1 sm:grid-cols-3 gap-3 sm:gap-5">
        <div className="card flex items-center gap-4">
          <div className="p-3 bg-indigo-50 rounded-2xl">
            <Layers className="w-6 h-6 text-indigo-500" />
          </div>
          <div>
            <p className="text-sm text-gray-500">Total items (all time)</p>
            <p className="text-2xl font-bold text-gray-900">
              {formatNumber(allTime.questions + allTime.flashcards + allTime.summaries)}
            </p>
          </div>
        </div>
        <div className="card flex items-center gap-4">
          <div className="p-3 bg-amber-50 rounded-2xl">
            <Zap className="w-6 h-6 text-amber-500" />
          </div>
          <div>
            <p className="text-sm text-gray-500">Tokens (all time)</p>
            <p className="text-2xl font-bold text-gray-900">{formatNumber(allTime.tokens)}</p>
          </div>
        </div>
        <div className="card flex items-center gap-4">
          <div className="p-3 bg-emerald-50 rounded-2xl">
            <DollarSign className="w-6 h-6 text-emerald-500" />
          </div>
          <div>
            <p className="text-sm text-gray-500">Est. cost (all time)</p>
            <p className="text-2xl font-bold text-gray-900">{formatCurrency(allTime.cost_usd)}</p>
          </div>
        </div>
      </div>

      {/* Question bank */}
      {bank && (
        <div className="card">
          <div className="flex items-center justify-between mb-4">
            <div>
              <h2 className="font-semibold text-gray-900">Shared question bank</h2>
              <p className="text-sm text-gray-500 mt-0.5">
                Banked questions served to rooms without calling the model.
              </p>
            </div>
            <div className="p-2 rounded-xl bg-primary/10">
              <Database className="w-5 h-5 text-primary" />
            </div>
          </div>
          <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
            {[
              { label: "Questions banked", value: bank.total_questions },
              { label: "Served from bank", value: bank.total_served },
              { label: "Distinct topics", value: bank.distinct_topics },
              { label: "Contributors", value: bank.contributors },
            ].map((s) => (
              <div key={s.label}>
                <p className="text-xs text-gray-500">{s.label}</p>
                <p className="text-xl font-bold text-gray-900 mt-0.5">
                  {formatNumber(s.value)}
                </p>
              </div>
            ))}
          </div>
          <p className="text-xs text-gray-400 mt-4 pt-4 border-t border-gray-100">
            +{formatNumber(bank.added_today)} today · +{formatNumber(bank.added_week)} this
            week · {formatNumber(bank.distinct_subjects)} subjects ·{" "}
            {formatNumber(bank.total_questions - bank.shared_questions)} withdrawn
          </p>
        </div>
      )}

      {/* Time series */}
      <div className="card">
        <div className="flex items-center justify-between mb-4 gap-3">
          <h2 className="font-semibold text-gray-900">
            {range === "daily" ? "Last 30 days" : "Last 12 months"}
          </h2>
          <div className="flex bg-gray-100 rounded-lg p-1">
            {(["daily", "monthly"] as const).map((r) => (
              <button
                key={r}
                onClick={() => setRange(r)}
                className={cn(
                  "px-3 py-1 text-sm font-medium rounded-md transition-colors capitalize",
                  range === r ? "bg-white text-gray-900 shadow-sm" : "text-gray-500 hover:text-gray-700"
                )}
              >
                {r}
              </button>
            ))}
          </div>
        </div>

        {hasSeriesData ? (
          <ResponsiveContainer width="100%" height={300}>
            <AreaChart data={series} margin={{ top: 5, right: 10, left: -10, bottom: 0 }}>
              <defs>
                <linearGradient id="gQuestions" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="5%" stopColor="#2D3186" stopOpacity={0.35} />
                  <stop offset="95%" stopColor="#2D3186" stopOpacity={0} />
                </linearGradient>
                <linearGradient id="gCards" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="5%" stopColor="#1FD6B0" stopOpacity={0.35} />
                  <stop offset="95%" stopColor="#1FD6B0" stopOpacity={0} />
                </linearGradient>
              </defs>
              <CartesianGrid strokeDasharray="3 3" stroke="#f0f0f0" />
              <XAxis
                dataKey="bucket"
                tickFormatter={axisLabel}
                tick={{ fontSize: 12, fill: "#9ca3af" }}
                axisLine={false}
                tickLine={false}
              />
              <YAxis tick={{ fontSize: 12, fill: "#9ca3af" }} axisLine={false} tickLine={false} />
              <Tooltip
                labelFormatter={(v) => axisLabel(String(v))}
                formatter={(value: number, name: string) => [formatNumber(value), name]}
                contentStyle={{ borderRadius: 12, border: "1px solid #f0f0f0", fontSize: 13 }}
              />
              <Legend wrapperStyle={{ fontSize: 13 }} />
              <Area
                type="monotone"
                dataKey="questions"
                name="Questions"
                stroke="#2D3186"
                strokeWidth={2}
                fill="url(#gQuestions)"
              />
              <Area
                type="monotone"
                dataKey="flashcards"
                name="Flashcards"
                stroke="#1FD6B0"
                strokeWidth={2}
                fill="url(#gCards)"
              />
            </AreaChart>
          </ResponsiveContainer>
        ) : (
          <EmptyState
            icon={Layers}
            title="No generation recorded yet"
            description="Counts start accumulating once migration 055 is applied and the backend generates its next batch."
          />
        )}
      </div>

      {/* Breakdown by type */}
      <div className="card">
        <h2 className="font-semibold text-gray-900 mb-4">By content type (last 30 days)</h2>
        {breakdown.length === 0 ? (
          <EmptyState icon={Layers} title="No activity in the last 30 days" />
        ) : (
          <>
            <ResponsiveContainer width="100%" height={220}>
              <BarChart data={breakdown} margin={{ top: 5, right: 10, left: -10, bottom: 0 }}>
                <CartesianGrid strokeDasharray="3 3" stroke="#f0f0f0" />
                <XAxis
                  dataKey="action_type"
                  tickFormatter={(t: string) => TYPE_LABELS[t] ?? t}
                  tick={{ fontSize: 12, fill: "#9ca3af" }}
                  axisLine={false}
                  tickLine={false}
                />
                <YAxis tick={{ fontSize: 12, fill: "#9ca3af" }} axisLine={false} tickLine={false} />
                <Tooltip
                  labelFormatter={(t) => TYPE_LABELS[String(t)] ?? String(t)}
                  formatter={(value: number) => [formatNumber(value), "Items"]}
                  contentStyle={{ borderRadius: 12, border: "1px solid #f0f0f0", fontSize: 13 }}
                />
                <Bar dataKey="items" fill="#2D3186" radius={[4, 4, 0, 0]} name="Items" />
              </BarChart>
            </ResponsiveContainer>

            <div className="overflow-x-auto mt-6">
              <table className="w-full text-sm">
                <thead>
                  <tr className="text-left text-gray-500 border-b border-gray-100">
                    <th className="pb-2 font-medium">Type</th>
                    <th className="pb-2 font-medium text-right">Items</th>
                    <th className="pb-2 font-medium text-right">Calls</th>
                    <th className="pb-2 font-medium text-right">Tokens</th>
                    <th className="pb-2 font-medium text-right">Avg time</th>
                    <th className="pb-2 font-medium text-right">Est. cost</th>
                  </tr>
                </thead>
                <tbody>
                  {breakdown.map((row) => (
                    <tr key={row.action_type} className="border-b border-gray-50 last:border-0">
                      <td className="py-2.5 font-medium text-gray-900">
                        {TYPE_LABELS[row.action_type] ?? row.action_type}
                      </td>
                      <td className="py-2.5 text-right text-gray-700">{formatNumber(row.items)}</td>
                      <td className="py-2.5 text-right text-gray-700">{formatNumber(row.calls)}</td>
                      <td className="py-2.5 text-right text-gray-700">{formatNumber(row.tokens)}</td>
                      <td className="py-2.5 text-right text-gray-700">
                        {(row.avg_ms / 1000).toFixed(1)}s
                      </td>
                      <td className="py-2.5 text-right text-gray-700">
                        {formatCurrency(row.cost_usd)}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </>
        )}
      </div>
    </div>
  );
}
