"use client";

import {
  AreaChart,
  Area,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
  PieChart,
  Pie,
  Cell,
  Legend,
  BarChart,
  Bar,
} from "recharts";
import StatCard from "@/components/ui/StatCard";
import { Users, FileText, Brain, BookOpen } from "lucide-react";
import { formatNumber } from "@/lib/utils";
import ActivationFunnel, { type FunnelData } from "./ActivationFunnel";

const COLORS = ["#2D3186", "#00E5CC", "#7C3AED", "#F59E0B", "#EF4444"];

interface Props {
  data: {
    dailyData: { date: string; signups: number; uploads: number; reviews: number }[];
    studySetBreakdown: { name: string; value: number }[];
    totals: {
      totalSignups: number;
      totalUploads: number;
      totalReviews: number;
      totalStudySets: number;
    };
    funnel: FunnelData | null;
  };
}

export default function AnalyticsClient({ data }: Props) {
  const { dailyData, studySetBreakdown, totals, funnel } = data;

  // Only show every 5th label to avoid crowding
  const tickFormatter = (val: string, index: number) =>
    index % 5 === 0 ? val : "";

  return (
    <div className="space-y-8">
      {/* Summary stats */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-5">
        <StatCard
          title="New Users (30d)"
          value={formatNumber(totals.totalSignups)}
          icon={Users}
          iconColor="text-primary"
          iconBg="bg-primary/10"
        />
        <StatCard
          title="Uploads (30d)"
          value={formatNumber(totals.totalUploads)}
          icon={FileText}
          iconColor="text-blue-600"
          iconBg="bg-blue-50"
        />
        <StatCard
          title="Study Sets (30d)"
          value={formatNumber(totals.totalStudySets)}
          icon={Brain}
          iconColor="text-purple-600"
          iconBg="bg-purple-50"
        />
        <StatCard
          title="Card Reviews (30d)"
          value={formatNumber(totals.totalReviews)}
          icon={BookOpen}
          iconColor="text-emerald-600"
          iconBg="bg-emerald-50"
        />
      </div>

      {/* Where new users stop — onboarding through the first finished quiz */}
      <ActivationFunnel data={funnel} />

      {/* Daily signups & uploads */}
      <div className="card">
        <h2 className="font-semibold text-gray-900 mb-6">
          Daily Activity — Last 30 Days
        </h2>
        <ResponsiveContainer width="100%" height={280}>
          <AreaChart data={dailyData} margin={{ top: 5, right: 10, left: -10, bottom: 0 }}>
            <defs>
              <linearGradient id="signupGrad" x1="0" y1="0" x2="0" y2="1">
                <stop offset="5%" stopColor="#2D3186" stopOpacity={0.15} />
                <stop offset="95%" stopColor="#2D3186" stopOpacity={0} />
              </linearGradient>
              <linearGradient id="uploadGrad" x1="0" y1="0" x2="0" y2="1">
                <stop offset="5%" stopColor="#00E5CC" stopOpacity={0.15} />
                <stop offset="95%" stopColor="#00E5CC" stopOpacity={0} />
              </linearGradient>
            </defs>
            <CartesianGrid strokeDasharray="3 3" stroke="#f0f0f0" />
            <XAxis
              dataKey="date"
              tick={{ fontSize: 11, fill: "#9CA3AF" }}
              tickFormatter={tickFormatter}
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
            />
            <Area
              type="monotone"
              dataKey="signups"
              stroke="#2D3186"
              strokeWidth={2}
              fill="url(#signupGrad)"
              name="New Users"
            />
            <Area
              type="monotone"
              dataKey="uploads"
              stroke="#00E5CC"
              strokeWidth={2}
              fill="url(#uploadGrad)"
              name="Uploads"
            />
            <Legend
              iconType="circle"
              iconSize={8}
              wrapperStyle={{ fontSize: "12px", paddingTop: "16px" }}
            />
          </AreaChart>
        </ResponsiveContainer>
      </div>

      {/* Two charts side by side */}
      <div className="grid grid-cols-1 xl:grid-cols-2 gap-5">
        {/* Card reviews bar chart */}
        <div className="card">
          <h2 className="font-semibold text-gray-900 mb-6">Daily Card Reviews</h2>
          <ResponsiveContainer width="100%" height={220}>
            <BarChart data={dailyData} margin={{ top: 5, right: 10, left: -10, bottom: 0 }}>
              <CartesianGrid strokeDasharray="3 3" stroke="#f0f0f0" />
              <XAxis
                dataKey="date"
                tick={{ fontSize: 11, fill: "#9CA3AF" }}
                tickFormatter={tickFormatter}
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
              />
              <Bar dataKey="reviews" fill="#2D3186" radius={[4, 4, 0, 0]} name="Reviews" />
            </BarChart>
          </ResponsiveContainer>
        </div>

        {/* Study set type breakdown */}
        <div className="card">
          <h2 className="font-semibold text-gray-900 mb-6">
            Study Set Types (30d)
          </h2>
          {studySetBreakdown.length === 0 ? (
            <div className="flex items-center justify-center h-[220px] text-gray-400 text-sm">
              No data yet
            </div>
          ) : (
            <ResponsiveContainer width="100%" height={220}>
              <PieChart>
                <Pie
                  data={studySetBreakdown}
                  cx="50%"
                  cy="45%"
                  innerRadius={55}
                  outerRadius={85}
                  paddingAngle={3}
                  dataKey="value"
                >
                  {studySetBreakdown.map((_, index) => (
                    <Cell
                      key={`cell-${index}`}
                      fill={COLORS[index % COLORS.length]}
                    />
                  ))}
                </Pie>
                <Tooltip
                  contentStyle={{
                    background: "#fff",
                    border: "1px solid #E5E7EB",
                    borderRadius: "12px",
                    fontSize: "13px",
                  }}
                  formatter={(value: number, name: string) => [value, name]}
                />
                <Legend
                  iconType="circle"
                  iconSize={8}
                  formatter={(value) =>
                    value.replace("_", " ").replace(/\b\w/g, (c) => c.toUpperCase())
                  }
                  wrapperStyle={{ fontSize: "12px" }}
                />
              </PieChart>
            </ResponsiveContainer>
          )}
        </div>
      </div>
    </div>
  );
}
