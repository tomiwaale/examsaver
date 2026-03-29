"use client";

import { useState } from "react";
import { Search, Zap, DollarSign, Activity, AlertCircle } from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import { formatDateTime, formatCurrency, formatNumber, cn } from "@/lib/utils";
import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  Tooltip,
  ResponsiveContainer,
  CartesianGrid,
} from "recharts";

interface LogRow {
  id: string;
  action_type: string;
  tokens_used: number;
  model: string;
  cost_usd: number;
  duration_ms: number;
  error: string | null;
  created_at: string;
  profiles?: { display_name: string } | null;
}

interface TypeStat {
  type: string;
  calls: number;
  tokens: number;
  cost: number;
}

interface Props {
  data: {
    logs: LogRow[];
    aggregates: { totalTokens: number; totalCost: number; totalCalls: number };
    typeBreakdown: TypeStat[];
  };
}

const ACTION_TYPES = [
  "all",
  "mcq",
  "flashcard",
  "fill_blank",
  "summary",
  "chat",
  "embed",
] as const;
type ActionFilter = (typeof ACTION_TYPES)[number];

const actionVariant: Record<string, "success" | "warning" | "info" | "purple" | "default"> = {
  mcq: "success",
  flashcard: "info",
  fill_blank: "warning",
  summary: "purple",
  chat: "default",
  embed: "default",
};

export default function AiLogsClient({ data }: Props) {
  const { logs, aggregates, typeBreakdown } = data;
  const [search, setSearch] = useState("");
  const [actionFilter, setActionFilter] = useState<ActionFilter>("all");

  const filtered = logs.filter((l) => {
    const matchSearch =
      !search ||
      l.action_type.includes(search.toLowerCase()) ||
      l.profiles?.display_name?.toLowerCase().includes(search.toLowerCase()) ||
      l.model.toLowerCase().includes(search.toLowerCase());

    const matchAction = actionFilter === "all" || l.action_type === actionFilter;
    return matchSearch && matchAction;
  });

  return (
    <div className="space-y-8">
      {/* Summary cards */}
      <div className="grid grid-cols-1 sm:grid-cols-3 gap-3 sm:gap-5">
        <div className="card flex items-center gap-4">
          <div className="p-3 bg-amber-50 rounded-2xl">
            <Zap className="w-6 h-6 text-amber-500" />
          </div>
          <div>
            <p className="text-sm text-gray-500">Tokens Used (30d)</p>
            <p className="text-2xl font-bold text-gray-900">
              {formatNumber(aggregates.totalTokens)}
            </p>
          </div>
        </div>
        <div className="card flex items-center gap-4">
          <div className="p-3 bg-emerald-50 rounded-2xl">
            <DollarSign className="w-6 h-6 text-emerald-600" />
          </div>
          <div>
            <p className="text-sm text-gray-500">AI Cost (30d)</p>
            <p className="text-2xl font-bold text-gray-900">
              {formatCurrency(aggregates.totalCost)}
            </p>
          </div>
        </div>
        <div className="card flex items-center gap-4">
          <div className="p-3 bg-primary/10 rounded-2xl">
            <Activity className="w-6 h-6 text-primary" />
          </div>
          <div>
            <p className="text-sm text-gray-500">Total API Calls (30d)</p>
            <p className="text-2xl font-bold text-gray-900">
              {formatNumber(aggregates.totalCalls)}
            </p>
          </div>
        </div>
      </div>

      {/* Type breakdown chart */}
      {typeBreakdown.length > 0 && (
        <div className="card">
          <h2 className="font-semibold text-gray-900 mb-6">
            API Calls by Type (30d)
          </h2>
          <ResponsiveContainer width="100%" height={200}>
            <BarChart
              data={typeBreakdown}
              margin={{ top: 5, right: 10, left: -10, bottom: 0 }}
            >
              <CartesianGrid strokeDasharray="3 3" stroke="#f0f0f0" />
              <XAxis
                dataKey="type"
                tick={{ fontSize: 11, fill: "#9CA3AF" }}
                axisLine={false}
                tickLine={false}
              />
              <YAxis
                tick={{ fontSize: 11, fill: "#9CA3AF" }}
                axisLine={false}
                tickLine={false}
              />
              <Tooltip
                contentStyle={{
                  background: "#fff",
                  border: "1px solid #E5E7EB",
                  borderRadius: "12px",
                  fontSize: "13px",
                }}
                formatter={(v: number) => [formatNumber(v), "Calls"]}
              />
              <Bar dataKey="calls" fill="#2D3186" radius={[4, 4, 0, 0]} />
            </BarChart>
          </ResponsiveContainer>

          {/* Cost table */}
          <div className="mt-6 overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="text-left border-b border-gray-100">
                  <th className="pb-2 font-medium text-gray-500">Type</th>
                  <th className="pb-2 font-medium text-gray-500 text-right">Calls</th>
                  <th className="pb-2 font-medium text-gray-500 text-right">Tokens</th>
                  <th className="pb-2 font-medium text-gray-500 text-right">Cost</th>
                </tr>
              </thead>
              <tbody>
                {typeBreakdown.map((row) => (
                  <tr key={row.type} className="border-b border-gray-50 last:border-0">
                    <td className="py-2 capitalize">
                      <Badge variant={actionVariant[row.type] ?? "default"}>
                        {row.type.replace("_", " ")}
                      </Badge>
                    </td>
                    <td className="py-2 text-right text-gray-600">
                      {formatNumber(row.calls)}
                    </td>
                    <td className="py-2 text-right text-gray-600">
                      {formatNumber(row.tokens)}
                    </td>
                    <td className="py-2 text-right font-medium text-gray-900">
                      {formatCurrency(row.cost)}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* Log table */}
      <div className="space-y-4">
        {/* Filters */}
        <div className="card flex flex-wrap items-center gap-4">
          <div className="relative flex-1 min-w-[200px]">
            <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
            <input
              type="text"
              placeholder="Search by user, action, or model…"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              className="input pl-9"
            />
          </div>
          <div className="flex gap-2 flex-wrap">
            {ACTION_TYPES.map((t) => (
              <button
                key={t}
                onClick={() => setActionFilter(t)}
                className={cn(
                  "px-3 py-1.5 rounded-lg text-sm font-medium transition-colors capitalize",
                  actionFilter === t
                    ? "bg-primary text-white"
                    : "bg-gray-100 text-gray-600 hover:bg-gray-200"
                )}
              >
                {t.replace("_", " ")}
              </button>
            ))}
          </div>
        </div>

        <div className="card p-0 overflow-hidden">
          {filtered.length === 0 ? (
            <EmptyState
              icon={Activity}
              title="No AI logs found"
              description="Logs appear here after users generate content"
            />
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead className="bg-gray-50 border-b border-gray-100">
                  <tr className="text-left">
                    <th className="px-6 py-3 font-medium text-gray-500">Action</th>
                    <th className="px-6 py-3 font-medium text-gray-500">User</th>
                    <th className="px-6 py-3 font-medium text-gray-500">Model</th>
                    <th className="px-6 py-3 font-medium text-gray-500">Tokens</th>
                    <th className="px-6 py-3 font-medium text-gray-500">Cost</th>
                    <th className="px-6 py-3 font-medium text-gray-500">Duration</th>
                    <th className="px-6 py-3 font-medium text-gray-500">Date</th>
                    <th className="px-6 py-3 font-medium text-gray-500">Status</th>
                  </tr>
                </thead>
                <tbody>
                  {filtered.map((log) => (
                    <tr
                      key={log.id}
                      className="border-b border-gray-50 last:border-0 hover:bg-gray-50/50 transition-colors"
                    >
                      <td className="px-6 py-3">
                        <Badge variant={actionVariant[log.action_type] ?? "default"}>
                          {log.action_type.replace("_", " ")}
                        </Badge>
                      </td>
                      <td className="px-6 py-3 text-gray-500">
                        {log.profiles?.display_name ?? "—"}
                      </td>
                      <td className="px-6 py-3 text-gray-500 font-mono text-xs">
                        {log.model}
                      </td>
                      <td className="px-6 py-3 text-gray-700 font-medium">
                        {formatNumber(log.tokens_used ?? 0)}
                      </td>
                      <td className="px-6 py-3 text-gray-700">
                        {formatCurrency(log.cost_usd ?? 0)}
                      </td>
                      <td className="px-6 py-3 text-gray-500">
                        {log.duration_ms ? `${log.duration_ms}ms` : "—"}
                      </td>
                      <td className="px-6 py-3 text-gray-400 text-xs whitespace-nowrap">
                        {formatDateTime(log.created_at)}
                      </td>
                      <td className="px-6 py-3">
                        {log.error ? (
                          <span
                            className="flex items-center gap-1 text-red-500 text-xs"
                            title={log.error}
                          >
                            <AlertCircle className="w-3.5 h-3.5" />
                            Error
                          </span>
                        ) : (
                          <span className="text-emerald-500 text-xs font-medium">
                            ✓ OK
                          </span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
