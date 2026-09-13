"use client";

import { useMemo, useState } from "react";
import Link from "next/link";
import {
  AlertTriangle,
  CalendarClock,
  Check,
  Copy,
  Download,
  Flame,
  Search,
  Snowflake,
  Trophy,
  UserPlus,
  Users,
  Wallet,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { cn, formatDate, formatNumber } from "@/lib/utils";
import type {
  CampaignBucket,
  CampaignEligibilityStats,
  CampaignEligibleUser,
  CampaignPlanSource,
  CampaignTarget,
} from "@/types/database";

// ── Display maps ─────────────────────────────────────────────────────────────

const SOURCE_META: Record<
  CampaignPlanSource,
  { label: string; variant: "success" | "warning" | "info" | "purple" | "default"; hint: string }
> = {
  paid:   { label: "Paid",   variant: "success", hint: "Charge on record — qualifies" },
  trial:  { label: "Trial",  variant: "warning", hint: "Free trial, no charge yet" },
  comped: { label: "Comped", variant: "info",    hint: "Plan granted by an admin, never charged" },
  bonus:  { label: "Bonus",  variant: "purple",  hint: "Referral bonus days, not a subscription" },
  none:   { label: "Free",   variant: "default", hint: "No paid plan" },
};

type TabKey = "eligible" | "upgrade" | "almost" | "reengage" | "excluded";

const STREAK_PRESETS = [5, 7, 10, 14];

// ── Helpers ──────────────────────────────────────────────────────────────────

function initials(name: string): string {
  return name.trim().slice(0, 1).toUpperCase() || "?";
}

/**
 * How much the independent activity count backs up the streak number. A streak
 * survives frozen days, so a large streak sitting on very few real study days
 * is exactly what a reviewer should look at before a payout goes out.
 */
function verification(activeDays: number, minStreak: number) {
  if (activeDays >= minStreak) return { variant: "success" as const, flag: false };
  if (activeDays >= Math.ceil(minStreak / 2)) return { variant: "warning" as const, flag: false };
  return { variant: "danger" as const, flag: true };
}

function Avatar({ url, name }: { url: string | null; name: string }) {
  return url ? (
    // eslint-disable-next-line @next/next/no-img-element
    <img src={url} alt="" className="w-8 h-8 rounded-full object-cover flex-shrink-0" />
  ) : (
    <div className="w-8 h-8 rounded-full bg-gray-200 text-gray-600 text-xs font-semibold flex items-center justify-center flex-shrink-0">
      {initials(name)}
    </div>
  );
}

function UserCell({
  name,
  username,
  email,
  phone,
  avatarUrl,
}: {
  name: string;
  username: string | null;
  email: string | null;
  phone: string | null;
  avatarUrl: string | null;
}) {
  return (
    <div className="flex items-center gap-3 min-w-0">
      <Avatar url={avatarUrl} name={name} />
      <div className="min-w-0">
        <p className="text-sm font-medium text-gray-900 truncate">
          {name}
          {username && <span className="text-gray-400 font-normal"> @{username}</span>}
        </p>
        <p className="text-xs text-gray-500 truncate">{email || phone || "—"}</p>
      </div>
    </div>
  );
}

// ── Component ────────────────────────────────────────────────────────────────

interface Props {
  eligible: CampaignEligibleUser[];
  nearMiss: CampaignEligibleUser[];
  upgrade: CampaignTarget[];
  almost: CampaignTarget[];
  reengage: CampaignTarget[];
  stats: CampaignEligibilityStats;
  minStreak: number;
  loadError: string | null;
}

export default function CampaignClient({
  eligible,
  nearMiss,
  upgrade,
  almost,
  reengage,
  stats,
  minStreak,
  loadError,
}: Props) {
  const [tab, setTab] = useState<TabKey>("eligible");
  const [search, setSearch] = useState("");
  const [copied, setCopied] = useState(false);

  const targetsByBucket: Record<CampaignBucket, CampaignTarget[]> = useMemo(
    () => ({ upgrade, almost, reengage }),
    [upgrade, almost, reengage]
  );

  const tabs: { key: TabKey; label: string; count: number }[] = [
    { key: "eligible", label: "Eligible now", count: eligible.length },
    { key: "upgrade", label: "Upgrade pool", count: upgrade.length },
    { key: "almost", label: "Almost there", count: almost.length },
    { key: "reengage", label: "Re-engage", count: reengage.length },
    { key: "excluded", label: "Excluded", count: nearMiss.length },
  ];

  const matches = (q: string, name: string, username: string | null, email: string | null) =>
    !q ||
    name.toLowerCase().includes(q) ||
    (username ?? "").toLowerCase().includes(q) ||
    (email ?? "").toLowerCase().includes(q);

  const q = search.trim().toLowerCase();

  const rows = useMemo(() => {
    if (tab === "eligible" || tab === "excluded") {
      const source = tab === "eligible" ? eligible : nearMiss;
      return source.filter((u) => matches(q, u.display_name, u.username, u.email));
    }
    return targetsByBucket[tab].filter((u) =>
      matches(q, u.display_name, u.username, u.email)
    );
  }, [tab, q, eligible, nearMiss, targetsByBucket]);

  const visibleEmails = useMemo(
    () => rows.map((r) => r.email).filter((e): e is string => !!e),
    [rows]
  );

  async function copyEmails() {
    try {
      await navigator.clipboard.writeText(visibleEmails.join(", "));
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch {
      setCopied(false);
    }
  }

  return (
    <div className="space-y-6">
      {/* Header */}
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold text-gray-900">Weekly campaign</h1>
          <p className="text-sm text-gray-500 mt-1 max-w-2xl">
            Entry to the weekly quiz needs both halves: a live streak of{" "}
            <strong>{minStreak} days</strong> and a subscription that has actually been
            charged. Trials, admin comps and referral bonus days are listed under{" "}
            <em>Excluded</em> rather than dropped, so you can see every call being made.
          </p>
        </div>

        {/* Streak bar — model a different requirement against the same live data */}
        <div className="flex items-center gap-1 bg-gray-100 rounded-xl p-1">
          {STREAK_PRESETS.map((n) => (
            <Link
              key={n}
              href={`/dashboard/campaign?streak=${n}`}
              className={cn(
                "px-3 py-1.5 rounded-lg text-sm font-medium transition-colors",
                n === minStreak
                  ? "bg-white text-gray-900 shadow-sm"
                  : "text-gray-500 hover:text-gray-900"
              )}
            >
              {n}d
            </Link>
          ))}
        </div>
      </div>

      {loadError && (
        <div className="flex items-start gap-3 rounded-xl border border-red-200 bg-red-50 p-4">
          <AlertTriangle className="w-5 h-5 text-red-600 flex-shrink-0 mt-0.5" />
          <div className="text-sm text-red-800">
            <p className="font-semibold">Could not load the eligibility list.</p>
            <p className="mt-1">
              {loadError} — an empty list below is not proof that nobody qualifies.
              If this mentions a missing function, migration 092 has not been run yet.
            </p>
          </div>
        </div>
      )}

      {/* Stats */}
      <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-6 gap-3">
        <StatTile
          label="Eligible now"
          value={formatNumber(stats.eligible)}
          hint={`Paid + ${minStreak}-day streak`}
          icon={Trophy}
          tone="success"
        />
        <StatTile
          label="Not studied today"
          value={formatNumber(stats.eligible_at_risk)}
          hint="Eligible, streak unspent"
          icon={CalendarClock}
          tone="warning"
        />
        <StatTile
          label="Paying subscribers"
          value={formatNumber(stats.paying_subscribers)}
          hint="Charge on record"
          icon={Wallet}
          tone="info"
        />
        <StatTile
          label="Upgrade pool"
          value={formatNumber(stats.upgrade_pool)}
          hint="Streak done, no plan"
          icon={UserPlus}
          tone="purple"
        />
        <StatTile
          label="Almost there"
          value={formatNumber(stats.almost_pool)}
          hint="Paid, streak short"
          icon={Flame}
          tone="warning"
        />
        <StatTile
          label="Re-engage"
          value={formatNumber(stats.reengage_pool)}
          hint="Paid, not studying"
          icon={Users}
          tone="danger"
        />
      </div>

      {/* Tabs */}
      <div className="flex flex-wrap items-center gap-2 border-b border-gray-200">
        {tabs.map((t) => (
          <button
            key={t.key}
            onClick={() => setTab(t.key)}
            className={cn(
              "px-3 py-2 text-sm font-medium border-b-2 -mb-px transition-colors",
              tab === t.key
                ? "border-primary text-gray-900"
                : "border-transparent text-gray-500 hover:text-gray-900"
            )}
          >
            {t.label}
            <span className="ml-1.5 text-xs text-gray-400">{t.count}</span>
          </button>
        ))}
      </div>

      {/* Why this tab exists */}
      <p className="text-sm text-gray-500 -mt-2">
        {tab === "eligible" &&
          "Everyone who can enter this week's quiz. Export this before you announce it — it is the payout record, and it changes every day."}
        {tab === "upgrade" &&
          "Free users already studying daily. They have done the hard half; only a subscription is missing. This is the warmest upgrade list the product can produce."}
        {tab === "almost" &&
          "Subscribers whose streak is alive but short. One reminder each day until they cross the line."}
        {tab === "reengage" &&
          "Subscribers who are paying and not showing up. They will churn next renewal unless something changes."}
        {tab === "excluded" &&
          "Streak requirement met, but the plan is a trial, an admin comp or referral bonus days — no money has been charged, so they do not qualify."}
      </p>

      {/* Toolbar */}
      <div className="flex flex-wrap items-center gap-3">
        <div className="relative flex-1 min-w-[220px]">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
          <input
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search name, username or email…"
            className="w-full pl-9 pr-3 py-2 text-sm rounded-xl border border-gray-200 focus:outline-none focus:ring-2 focus:ring-primary/20"
          />
        </div>

        <button
          onClick={copyEmails}
          disabled={visibleEmails.length === 0}
          className="inline-flex items-center gap-2 px-3 py-2 text-sm font-medium rounded-xl border border-gray-200 text-gray-700 hover:bg-gray-50 disabled:opacity-40 disabled:cursor-not-allowed"
        >
          {copied ? <Check className="w-4 h-4 text-green-600" /> : <Copy className="w-4 h-4" />}
          {copied ? "Copied" : `Copy ${visibleEmails.length} emails`}
        </button>

        <a
          href={`/api/admin/campaign/export?type=${tab}&streak=${minStreak}`}
          className="inline-flex items-center gap-2 px-3 py-2 text-sm font-medium rounded-xl bg-primary text-white hover:opacity-90"
        >
          <Download className="w-4 h-4" />
          Export CSV
        </a>
      </div>

      {/* Table */}
      {rows.length === 0 ? (
        <EmptyState
          icon={Trophy}
          title="Nobody in this list yet"
          description={
            tab === "eligible"
              ? `No one is both charged and carrying a live ${minStreak}-day streak right now.`
              : "Nothing matches the current filter."
          }
        />
      ) : tab === "eligible" || tab === "excluded" ? (
        <EligibleTable rows={rows as CampaignEligibleUser[]} minStreak={minStreak} />
      ) : (
        <TargetTable rows={rows as CampaignTarget[]} bucket={tab as CampaignBucket} />
      )}
    </div>
  );
}

// ── Tables ───────────────────────────────────────────────────────────────────

function EligibleTable({
  rows,
  minStreak,
}: {
  rows: CampaignEligibleUser[];
  minStreak: number;
}) {
  return (
    <div className="card overflow-x-auto">
      <table className="w-full text-sm">
        <thead>
          <tr className="border-b border-gray-100 text-left text-xs font-medium text-gray-500">
            <th className="px-4 py-3">User</th>
            <th className="px-4 py-3">Plan</th>
            <th className="px-4 py-3">Streak</th>
            <th className="px-4 py-3">Verified days</th>
            <th className="px-4 py-3">Quizzes 7d</th>
            <th className="px-4 py-3">XP</th>
            <th className="px-4 py-3">Joined</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((u) => {
            const source = SOURCE_META[u.plan_source];
            const v = verification(u.active_days_7d, minStreak);
            return (
              <tr key={u.user_id} className="border-b border-gray-50 last:border-0">
                <td className="px-4 py-3">
                  <UserCell
                    name={u.display_name}
                    username={u.username}
                    email={u.email}
                    phone={u.phone}
                    avatarUrl={u.avatar_url}
                  />
                </td>
                <td className="px-4 py-3">
                  <div className="flex items-center gap-1.5">
                    <Badge variant={source.variant}>{source.label}</Badge>
                    {/* A recent winner sits out two weeks. Shown rather than
                        filtered, so the exclusion is a decision you can see
                        before a payout, not a row that quietly isn't there. */}
                    {u.in_cooldown && (
                      <Badge variant="warning">
                        {u.cooldown_until
                          ? `Sits out to ${u.cooldown_until}`
                          : "Sits out"}
                      </Badge>
                    )}
                    <span className="text-xs text-gray-400 capitalize">{u.plan}</span>
                  </div>
                </td>
                <td className="px-4 py-3">
                  <div className="flex items-center gap-1.5">
                    <Flame className="w-3.5 h-3.5 text-orange-500" />
                    <span className="font-semibold text-gray-900">{u.streak}</span>
                    {!u.studied_today && (
                      <span
                        title="Alive, but they have not studied today yet"
                        className="w-1.5 h-1.5 rounded-full bg-amber-400"
                      />
                    )}
                    {u.freeze_active && (
                      <Snowflake
                        className="w-3.5 h-3.5 text-blue-400"
                        aria-label="A freeze is holding this streak up"
                      />
                    )}
                  </div>
                </td>
                <td className="px-4 py-3">
                  <div className="flex items-center gap-1.5">
                    <Badge variant={v.variant}>
                      {u.active_days_7d}/{Math.min(minStreak, 7)}
                    </Badge>
                    {v.flag && (
                      <AlertTriangle
                        className="w-3.5 h-3.5 text-red-500"
                        aria-label="Streak far ahead of real study activity — check before paying"
                      />
                    )}
                  </div>
                </td>
                <td className="px-4 py-3 text-gray-600">{u.quizzes_7d}</td>
                <td className="px-4 py-3 text-gray-600">{formatNumber(u.xp)}</td>
                <td className="px-4 py-3 text-gray-500 whitespace-nowrap">
                  {formatDate(u.joined_at)}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

function TargetTable({ rows, bucket }: { rows: CampaignTarget[]; bucket: CampaignBucket }) {
  return (
    <div className="card overflow-x-auto">
      <table className="w-full text-sm">
        <thead>
          <tr className="border-b border-gray-100 text-left text-xs font-medium text-gray-500">
            <th className="px-4 py-3">User</th>
            <th className="px-4 py-3">Plan</th>
            <th className="px-4 py-3">Streak</th>
            <th className="px-4 py-3">
              {bucket === "upgrade" ? "Missing" : "Days to qualify"}
            </th>
            <th className="px-4 py-3">XP</th>
            <th className="px-4 py-3">Joined</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((u) => {
            const source = SOURCE_META[u.plan_source];
            return (
              <tr key={u.user_id} className="border-b border-gray-50 last:border-0">
                <td className="px-4 py-3">
                  <UserCell
                    name={u.display_name}
                    username={u.username}
                    email={u.email}
                    phone={u.phone}
                    avatarUrl={u.avatar_url}
                  />
                </td>
                <td className="px-4 py-3">
                  <Badge variant={source.variant}>{source.label}</Badge>
                </td>
                <td className="px-4 py-3">
                  <div className="flex items-center gap-1.5">
                    <Flame className="w-3.5 h-3.5 text-orange-500" />
                    <span className="font-semibold text-gray-900">{u.streak}</span>
                  </div>
                </td>
                <td className="px-4 py-3">
                  {bucket === "upgrade" ? (
                    <Badge variant="purple">Subscription</Badge>
                  ) : u.days_to_qualify === null ? (
                    <span className="text-gray-400">Streak restart</span>
                  ) : (
                    <span className="text-gray-900 font-medium">
                      {u.days_to_qualify} {u.days_to_qualify === 1 ? "day" : "days"}
                    </span>
                  )}
                </td>
                <td className="px-4 py-3 text-gray-600">{formatNumber(u.xp)}</td>
                <td className="px-4 py-3 text-gray-500 whitespace-nowrap">
                  {formatDate(u.joined_at)}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}
