"use client";

import { useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import {
  Search,
  Gift,
  Ban,
  Clock,
  CheckCircle2,
  TrendingUp,
  Trophy,
  Users,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { cn, formatDateTime, timeAgo } from "@/lib/utils";
import type { ReferralLeader, ReferralStats, ReferralStatus } from "@/types/database";
import type { ReferralRow } from "./page";

const STATUS_META: Record<
  ReferralStatus,
  { label: string; variant: "info" | "warning" | "success" | "default" }
> = {
  pending: { label: "Pending", variant: "info" },
  qualified: { label: "Qualified (capped)", variant: "warning" },
  rewarded: { label: "Rewarded", variant: "success" },
  void: { label: "Void", variant: "default" },
};

const STATUS_ORDER: ReferralStatus[] = ["pending", "qualified", "rewarded", "void"];

interface Props {
  initialReferrals: ReferralRow[];
  stats: ReferralStats;
  leaders: ReferralLeader[];
}

export default function ReferralsClient({ initialReferrals, stats, leaders }: Props) {
  const router = useRouter();
  const [referrals, setReferrals] = useState(initialReferrals);
  const [query, setQuery] = useState("");
  const [statusFilter, setStatusFilter] = useState<ReferralStatus | "all">("all");
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    return referrals.filter((r) => {
      if (statusFilter !== "all" && r.status !== statusFilter) return false;
      if (!q) return true;
      return (
        r.referral_code.toLowerCase().includes(q) ||
        (r.referrer?.display_name ?? "").toLowerCase().includes(q) ||
        (r.referrer?.email ?? "").toLowerCase().includes(q) ||
        (r.referee?.display_name ?? "").toLowerCase().includes(q) ||
        (r.referee?.email ?? "").toLowerCase().includes(q)
      );
    });
  }, [referrals, query, statusFilter]);

  async function voidReferral(id: string) {
    const reason = window.prompt(
      "Why is this referral being voided? The granted days are clawed back."
    );
    if (reason === null) return;

    setBusyId(id);
    setError(null);
    try {
      const res = await fetch("/api/admin/referrals", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ id, reason }),
      });
      if (!res.ok) {
        const body = (await res.json()) as { error?: string };
        throw new Error(body.error ?? "Could not void that referral.");
      }
      setReferrals((prev) =>
        prev.map((r) =>
          r.id === id ? { ...r, status: "void" as ReferralStatus, void_reason: reason } : r
        )
      );
      // Pull fresh stats — the tiles above are server-rendered.
      router.refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Something went wrong.");
    } finally {
      setBusyId(null);
    }
  }

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-gray-900">Referrals</h1>
        <p className="text-sm text-gray-500 mt-1">
          Users earn 7 days of premium when someone they invited signs up and
          uploads their first material. Capped at 10 per month, 30 lifetime.
        </p>
      </div>

      <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
        <StatTile label="Total invites" value={stats.total} icon={Users} />
        <StatTile label="Rewarded" value={stats.rewarded} icon={CheckCircle2} tone="success" />
        <StatTile
          label="Days granted"
          value={stats.days_granted}
          hint="Net of clawbacks"
          icon={Gift}
          tone="purple"
        />
        <StatTile
          label="Live bonuses"
          value={stats.active_bonuses}
          hint="Users on free premium right now"
          icon={TrendingUp}
          tone="info"
        />
      </div>

      <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
        <StatTile label="Pending" value={stats.pending} icon={Clock} />
        <StatTile label="Qualified (capped)" value={stats.qualified} tone="warning" />
        <StatTile label="Voided" value={stats.voided} icon={Ban} tone="danger" />
        <StatTile label="New this week" value={stats.last_7_days} />
      </div>

      {leaders.length > 0 && (
        <div className="card p-4">
          <div className="flex items-center gap-2 mb-3">
            <Trophy className="w-4 h-4 text-amber-500" />
            <h2 className="font-medium text-gray-900">Top referrers</h2>
            <span className="text-xs text-gray-400">
              — a sudden spike here is usually farming, not virality
            </span>
          </div>
          <div className="space-y-1">
            {leaders.map((l, i) => (
              <div
                key={l.referrer_id}
                className="flex items-center justify-between text-sm py-1.5 border-b border-gray-50 last:border-0"
              >
                <span className="flex items-center gap-3">
                  <span className="text-gray-400 w-4 tabular-nums">{i + 1}</span>
                  <span className="text-gray-900">{l.display_name}</span>
                  <span className="text-gray-400 text-xs">{l.email}</span>
                </span>
                <span className="text-gray-600 tabular-nums">
                  {l.rewarded_count} invites · {l.days_earned}d
                </span>
              </div>
            ))}
          </div>
        </div>
      )}

      {error && (
        <div className="rounded-lg bg-red-50 border border-red-200 px-4 py-3 text-sm text-red-700">
          {error}
        </div>
      )}

      <div className="flex flex-col sm:flex-row gap-3">
        <div className="relative flex-1">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
          <input
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Search by code, referrer or invited user…"
            className="w-full pl-9 pr-3 py-2 border border-gray-200 rounded-lg text-sm"
          />
        </div>
        <div className="flex gap-1 flex-wrap">
          <FilterChip
            label="All"
            active={statusFilter === "all"}
            onClick={() => setStatusFilter("all")}
          />
          {STATUS_ORDER.map((s) => (
            <FilterChip
              key={s}
              label={STATUS_META[s].label}
              active={statusFilter === s}
              onClick={() => setStatusFilter(s)}
            />
          ))}
        </div>
      </div>

      {filtered.length === 0 ? (
        <EmptyState
          icon={Gift}
          title="No referrals yet"
          description="Invites will appear here as soon as users start sharing their codes."
        />
      ) : (
        <div className="card overflow-hidden">
          <table className="w-full text-sm">
            <thead className="bg-gray-50 text-left text-xs uppercase text-gray-500">
              <tr>
                <th className="px-4 py-3 font-medium">Referrer</th>
                <th className="px-4 py-3 font-medium">Invited</th>
                <th className="px-4 py-3 font-medium">Code</th>
                <th className="px-4 py-3 font-medium">Status</th>
                <th className="px-4 py-3 font-medium">Days</th>
                <th className="px-4 py-3 font-medium">Joined</th>
                <th className="px-4 py-3 font-medium" />
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {filtered.map((r) => (
                <tr key={r.id} className="hover:bg-gray-50">
                  <td className="px-4 py-3">
                    <div className="text-gray-900">
                      {r.referrer?.display_name ?? "—"}
                    </div>
                    <div className="text-xs text-gray-400">{r.referrer?.email}</div>
                  </td>
                  <td className="px-4 py-3">
                    <div className="text-gray-900">
                      {r.referee?.display_name ?? "—"}
                    </div>
                    <div className="text-xs text-gray-400">{r.referee?.email}</div>
                  </td>
                  <td className="px-4 py-3 font-mono text-xs text-gray-600">
                    {r.referral_code}
                  </td>
                  <td className="px-4 py-3">
                    <Badge variant={STATUS_META[r.status].variant}>
                      {STATUS_META[r.status].label}
                    </Badge>
                    {r.void_reason && (
                      <div className="text-xs text-gray-400 mt-1">{r.void_reason}</div>
                    )}
                  </td>
                  <td className="px-4 py-3 tabular-nums text-gray-600">
                    {r.reward_days ? `+${r.reward_days}` : "—"}
                  </td>
                  <td className="px-4 py-3 text-gray-500" title={formatDateTime(r.created_at)}>
                    {timeAgo(r.created_at)}
                  </td>
                  <td className="px-4 py-3 text-right">
                    {r.status !== "void" && (
                      <button
                        onClick={() => voidReferral(r.id)}
                        disabled={busyId === r.id}
                        className="text-xs text-red-600 hover:text-red-700 disabled:opacity-40"
                      >
                        {busyId === r.id ? "Voiding…" : "Void"}
                      </button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}

function FilterChip({
  label,
  active,
  onClick,
}: {
  label: string;
  active: boolean;
  onClick: () => void;
}) {
  return (
    <button
      onClick={onClick}
      className={cn(
        "px-3 py-2 rounded-lg text-sm border transition-colors",
        active
          ? "bg-gray-900 text-white border-gray-900"
          : "bg-white text-gray-600 border-gray-200 hover:bg-gray-50"
      )}
    >
      {label}
    </button>
  );
}
