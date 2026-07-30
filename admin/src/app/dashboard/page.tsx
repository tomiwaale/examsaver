import { createAdminClient } from "@/lib/supabase/server";
import StatCard from "@/components/ui/StatCard";
import { Users, FileText, Brain, DollarSign, Zap as ZapIcon, Radio } from "lucide-react";
import { formatNumber, formatCurrency } from "@/lib/utils";
import Badge from "@/components/ui/Badge";

// Matches the 2-minute "online" window used by get_following_presence() in
// supabase/migrations/062_friend_presence.sql, fed by the app's foreground
// heartbeat (every ~45s).
const ONLINE_WINDOW_MS = 2 * 60 * 1000;

async function getDashboardStats() {
  const supabase = createAdminClient();

  const [
    { count: totalUsers },
    { count: onlineNow },
    { count: totalMaterials },
    { count: totalStudySets },
    { data: aiStats },
    { data: recentUsers },
    { data: recentMaterials },
  ] = await Promise.all([
    supabase.from("profiles").select("*", { count: "exact", head: true }),
    supabase
      .from("profiles")
      .select("*", { count: "exact", head: true })
      .gte("last_seen_at", new Date(Date.now() - ONLINE_WINDOW_MS).toISOString()),
    supabase.from("materials").select("*", { count: "exact", head: true }),
    supabase.from("study_sets").select("*", { count: "exact", head: true }),
    supabase
      .from("ai_logs")
      .select("tokens_used, cost_usd")
      .gte("created_at", new Date(Date.now() - 30 * 24 * 60 * 60 * 1000).toISOString()),
    supabase
      .from("profiles")
      .select("id, display_name, avatar_url, created_at, role")
      .order("created_at", { ascending: false })
      .limit(5),
    supabase
      .from("materials")
      .select("id, title, file_name, status, created_at, profiles(display_name)")
      .order("created_at", { ascending: false })
      .limit(5),
  ]);

  const totalTokens = aiStats?.reduce((acc, r) => acc + (r.tokens_used ?? 0), 0) ?? 0;
  const totalCost = aiStats?.reduce((acc, r) => acc + (r.cost_usd ?? 0), 0) ?? 0;

  return {
    totalUsers: totalUsers ?? 0,
    onlineNow: onlineNow ?? 0,
    totalMaterials: totalMaterials ?? 0,
    totalStudySets: totalStudySets ?? 0,
    totalTokens,
    totalCost,
    recentUsers: recentUsers ?? [],
    recentMaterials: recentMaterials ?? [],
  };
}

export default async function DashboardPage() {
  const stats = await getDashboardStats();

  const statusVariant: Record<string, "success" | "warning" | "danger" | "default"> = {
    ready: "success",
    processing: "warning",
    error: "danger",
    flagged: "danger",
  };

  return (
    <div className="space-y-6">
      {/* Stat cards */}
      <div className="grid grid-cols-2 lg:grid-cols-5 gap-3 sm:gap-5">
        <StatCard
          title="Online Now"
          value={formatNumber(stats.onlineNow)}
          icon={Radio}
          iconColor="text-emerald-600"
          iconBg="bg-emerald-50"
        />
        <StatCard
          title="Total Users"
          value={formatNumber(stats.totalUsers)}
          change={12}
          icon={Users}
          iconColor="text-primary"
          iconBg="bg-primary/10"
        />
        <StatCard
          title="Documents"
          value={formatNumber(stats.totalMaterials)}
          change={8}
          icon={FileText}
          iconColor="text-blue-600"
          iconBg="bg-blue-50"
        />
        <StatCard
          title="Study Sets"
          value={formatNumber(stats.totalStudySets)}
          change={23}
          icon={Brain}
          iconColor="text-purple-600"
          iconBg="bg-purple-50"
        />
        <StatCard
          title="AI Cost (30d)"
          value={formatCurrency(stats.totalCost)}
          change={-5}
          icon={DollarSign}
          iconColor="text-emerald-600"
          iconBg="bg-emerald-50"
        />
      </div>

      {/* Quick metrics + Recent sign-ups */}
      <div className="grid grid-cols-1 xl:grid-cols-3 gap-5">
        {/* Quick metrics */}
        <div className="card space-y-3">
          <h2 className="font-semibold text-gray-900">Quick Metrics</h2>
          {[
            { label: "Tokens used (30d)", value: formatNumber(stats.totalTokens), color: "text-amber-500" },
            { label: "Study sets generated", value: formatNumber(stats.totalStudySets), color: "text-purple-500" },
            { label: "Total documents", value: formatNumber(stats.totalMaterials), color: "text-blue-500" },
            { label: "Registered users", value: formatNumber(stats.totalUsers), color: "text-primary" },
          ].map((m) => (
            <div key={m.label} className="flex items-center justify-between py-2 border-b border-gray-50 last:border-0">
              <span className="text-sm text-gray-500">{m.label}</span>
              <span className={`font-semibold text-sm ${m.color}`}>{m.value}</span>
            </div>
          ))}
        </div>

        {/* Recent sign-ups */}
        <div className="card xl:col-span-2">
          <div className="flex items-center justify-between mb-4">
            <h2 className="font-semibold text-gray-900">Recent Sign-ups</h2>
            <a href="/dashboard/users" className="text-sm text-primary hover:underline font-medium">
              View all →
            </a>
          </div>
          <div className="space-y-3">
            {stats.recentUsers.length === 0 ? (
              <p className="text-sm text-gray-400 text-center py-6">No users yet</p>
            ) : (
              stats.recentUsers.map((user: any) => (
                <div key={user.id} className="flex items-center gap-3 py-2 border-b border-gray-50 last:border-0">
                  <div className="w-8 h-8 rounded-full bg-primary/10 flex items-center justify-center flex-shrink-0">
                    <span className="text-primary font-bold text-xs">
                      {(user.display_name ?? "?")[0].toUpperCase()}
                    </span>
                  </div>
                  <div className="flex-1 min-w-0">
                    <p className="font-medium text-sm text-gray-900 truncate">{user.display_name}</p>
                    <p className="text-xs text-gray-400 capitalize">{user.role}</p>
                  </div>
                  <span className="text-xs text-gray-400 flex-shrink-0">
                    {new Date(user.created_at).toLocaleDateString()}
                  </span>
                </div>
              ))
            )}
          </div>
        </div>
      </div>

      {/* Recent uploads */}
      <div className="card">
        <div className="flex items-center justify-between mb-4">
          <h2 className="font-semibold text-gray-900">Recent Uploads</h2>
          <a href="/dashboard/moderation" className="text-sm text-primary hover:underline font-medium">
            View all →
          </a>
        </div>

        {stats.recentMaterials.length === 0 ? (
          <p className="text-sm text-gray-400 text-center py-6">No uploads yet</p>
        ) : (
          <>
            {/* Desktop table */}
            <div className="hidden sm:block overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="text-left text-gray-400 border-b border-gray-100">
                    <th className="pb-3 font-medium">Document</th>
                    <th className="pb-3 font-medium">Uploaded by</th>
                    <th className="pb-3 font-medium">Status</th>
                    <th className="pb-3 font-medium">Date</th>
                  </tr>
                </thead>
                <tbody>
                  {stats.recentMaterials.map((m: any) => (
                    <tr key={m.id} className="border-b border-gray-50 last:border-0 hover:bg-gray-50/50 transition-colors">
                      <td className="py-3 font-medium text-gray-900 truncate max-w-[200px]">
                        {m.title ?? m.file_name}
                      </td>
                      <td className="py-3 text-gray-500">
                        {(m.profiles as any)?.display_name ?? "—"}
                      </td>
                      <td className="py-3">
                        <Badge variant={statusVariant[m.status] ?? "default"}>{m.status}</Badge>
                      </td>
                      <td className="py-3 text-gray-400 whitespace-nowrap">
                        {new Date(m.created_at).toLocaleDateString()}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            {/* Mobile cards */}
            <div className="sm:hidden space-y-3">
              {stats.recentMaterials.map((m: any) => (
                <div key={m.id} className="flex items-center gap-3 py-2 border-b border-gray-50 last:border-0">
                  <div className="flex-1 min-w-0">
                    <p className="font-medium text-sm text-gray-900 truncate">{m.title ?? m.file_name}</p>
                    <p className="text-xs text-gray-400">
                      {(m.profiles as any)?.display_name ?? "—"} · {new Date(m.created_at).toLocaleDateString()}
                    </p>
                  </div>
                  <Badge variant={statusVariant[m.status] ?? "default"}>{m.status}</Badge>
                </div>
              ))}
            </div>
          </>
        )}
      </div>
    </div>
  );
}
