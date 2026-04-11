"use client";

import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
  Cell,
} from "recharts";
import StatCard from "@/components/ui/StatCard";
import { Clock, Users, Zap, TrendingUp } from "lucide-react";
import { formatNumber } from "@/lib/utils";

const FEATURE_COLORS: Record<string, string> = {
  home:       "#2D3186",
  materials:  "#00E5CC",
  practice:   "#7C3AED",
  flashcards: "#F59E0B",
  mcq:        "#EF4444",
  fill_blank: "#10B981",
  summary:    "#3B82F6",
  social:     "#EC4899",
  profile:    "#8B5CF6",
  chat:       "#F97316",
  challenge:  "#06B6D4",
  quiz_room:  "#84CC16",
};

const FALLBACK_COLOR = "#9CA3AF";

function fmtDuration(seconds: number): string {
  if (seconds < 60) return `${seconds}s`;
  const m = Math.floor(seconds / 60);
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  const rem = m % 60;
  return rem > 0 ? `${h}h ${rem}m` : `${h}h`;
}

function featureLabel(f: string): string {
  return f.replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
}

interface UserStat {
  userId: string;
  displayName: string;
  avatarUrl: string | null;
  totalSeconds: number;
  sessionCount: number;
  avgSessionSeconds: number;
  topFeature: string | null;
}

interface Props {
  data: {
    featureBreakdown: { name: string; count: number }[];
    userStats: UserStat[];
    totals: {
      totalSessions: number;
      totalSeconds: number;
      avgSessionSeconds: number;
      activeUsers: number;
      topFeature: string;
    };
  };
}

export default function EngagementClient({ data }: Props) {
  const { featureBreakdown, userStats, totals } = data;

  return (
    <div className="space-y-8">
      {/* Header */}
      <div>
        <h1 className="text-2xl font-bold text-gray-900">Engagement</h1>
        <p className="text-sm text-gray-500 mt-1">
          Time spent and feature usage — last 30 days
        </p>
      </div>

      {/* Summary stats */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-5">
        <StatCard
          title="Active Users (30d)"
          value={formatNumber(totals.activeUsers)}
          icon={Users}
          iconColor="text-primary"
          iconBg="bg-primary/10"
        />
        <StatCard
          title="Total Sessions (30d)"
          value={formatNumber(totals.totalSessions)}
          icon={TrendingUp}
          iconColor="text-emerald-600"
          iconBg="bg-emerald-50"
        />
        <StatCard
          title="Avg Session Duration"
          value={fmtDuration(totals.avgSessionSeconds)}
          icon={Clock}
          iconColor="text-blue-600"
          iconBg="bg-blue-50"
        />
        <StatCard
          title="Top Feature"
          value={featureLabel(totals.topFeature)}
          icon={Zap}
          iconColor="text-purple-600"
          iconBg="bg-purple-50"
        />
      </div>

      {/* Feature usage chart */}
      <div className="card">
        <h2 className="font-semibold text-gray-900 mb-6">Feature Usage (30d)</h2>
        {featureBreakdown.length === 0 ? (
          <div className="flex items-center justify-center h-48 text-gray-400 text-sm">
            No feature events recorded yet
          </div>
        ) : (
          <ResponsiveContainer width="100%" height={260}>
            <BarChart
              data={featureBreakdown}
              margin={{ top: 5, right: 10, left: -10, bottom: 5 }}
            >
              <CartesianGrid strokeDasharray="3 3" stroke="#f0f0f0" />
              <XAxis
                dataKey="name"
                tick={{ fontSize: 11, fill: "#9CA3AF" }}
                tickFormatter={featureLabel}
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
                formatter={(value: number, name: string) => [
                  value,
                  featureLabel(name),
                ]}
                labelFormatter={featureLabel}
              />
              <Bar dataKey="count" radius={[4, 4, 0, 0]} name="Sessions">
                {featureBreakdown.map((entry) => (
                  <Cell
                    key={entry.name}
                    fill={FEATURE_COLORS[entry.name] ?? FALLBACK_COLOR}
                  />
                ))}
              </Bar>
            </BarChart>
          </ResponsiveContainer>
        )}
      </div>

      {/* Per-user table */}
      <div className="card overflow-hidden p-0">
        <div className="px-6 py-4 border-b border-gray-100">
          <h2 className="font-semibold text-gray-900">User Breakdown (30d)</h2>
          <p className="text-xs text-gray-400 mt-0.5">
            Sorted by total time spent · top 100 users
          </p>
        </div>

        {userStats.length === 0 ? (
          <div className="flex items-center justify-center h-40 text-gray-400 text-sm">
            No session data recorded yet
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-gray-100 text-xs text-gray-400 uppercase tracking-wide">
                  <th className="px-6 py-3 text-left font-medium">#</th>
                  <th className="px-6 py-3 text-left font-medium">User</th>
                  <th className="px-6 py-3 text-right font-medium">Total Time</th>
                  <th className="px-6 py-3 text-right font-medium">Sessions</th>
                  <th className="px-6 py-3 text-right font-medium">Avg Session</th>
                  <th className="px-6 py-3 text-left font-medium">Top Feature</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-50">
                {userStats.map((u, i) => (
                  <tr
                    key={u.userId}
                    className="hover:bg-gray-50 transition-colors"
                  >
                    <td className="px-6 py-3 text-gray-400 text-xs">{i + 1}</td>
                    <td className="px-6 py-3">
                      <div className="flex items-center gap-3">
                        {u.avatarUrl ? (
                          // eslint-disable-next-line @next/next/no-img-element
                          <img
                            src={u.avatarUrl}
                            alt=""
                            className="w-7 h-7 rounded-full object-cover flex-shrink-0"
                          />
                        ) : (
                          <div className="w-7 h-7 rounded-full bg-primary/10 flex items-center justify-center flex-shrink-0 text-xs font-bold text-primary">
                            {u.displayName.charAt(0).toUpperCase()}
                          </div>
                        )}
                        <span className="font-medium text-gray-900 truncate max-w-[160px]">
                          {u.displayName}
                        </span>
                      </div>
                    </td>
                    <td className="px-6 py-3 text-right font-mono text-gray-700">
                      {fmtDuration(u.totalSeconds)}
                    </td>
                    <td className="px-6 py-3 text-right text-gray-600">
                      {u.sessionCount}
                    </td>
                    <td className="px-6 py-3 text-right font-mono text-gray-600">
                      {fmtDuration(u.avgSessionSeconds)}
                    </td>
                    <td className="px-6 py-3">
                      {u.topFeature ? (
                        <span
                          className="inline-flex items-center px-2 py-0.5 rounded-full text-xs font-medium text-white"
                          style={{
                            backgroundColor:
                              FEATURE_COLORS[u.topFeature] ?? FALLBACK_COLOR,
                          }}
                        >
                          {featureLabel(u.topFeature)}
                        </span>
                      ) : (
                        <span className="text-gray-300">—</span>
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
  );
}
