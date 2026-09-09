"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import {
  Activity, AlertTriangle, CheckCircle2, Clock, Loader2, Medal, Radio,
  RefreshCw, StopCircle, Users, WifiOff,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { createClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";
import type { CompetitionAnalytics, CompetitionResultRow } from "@/types/database";

/**
 * A refetch is cheap but not free, and a room of 200 students answering at once
 * produces a burst of row updates. Collapse them into one reload.
 */
const REALTIME_DEBOUNCE_MS = 1200;

/**
 * Safety net. Realtime carries every change we care about, but a dropped
 * socket on a wall-mounted dashboard would silently freeze the numbers, and a
 * frozen live monitor is worse than a slow one.
 */
const POLL_INTERVAL_MS = 20000;

function clock(seconds: number) {
  const m = Math.floor(seconds / 60);
  return `${m}:${String(Math.floor(seconds % 60)).padStart(2, "0")}`;
}

function initials(name: string | null, email: string | null) {
  return (name || email || "?").trim().slice(0, 1).toUpperCase();
}

function elapsedSince(iso: string | null): number {
  if (!iso) return 0;
  return Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
}

interface Props {
  orgId: string;
  initialAnalytics: CompetitionAnalytics;
}

export default function LiveMonitorClient({ orgId, initialAnalytics }: Props) {
  const router = useRouter();
  const [analytics, setAnalytics] = useState(initialAnalytics);
  const [connected, setConnected] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [lastUpdated, setLastUpdated] = useState<Date>(new Date());
  const [ending, setEnding] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // Re-render once a second so every elapsed timer ticks without a refetch.
  const [, setTick] = useState(0);

  const { competition, overview, results } = analytics;
  const debounceRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const refresh = useCallback(async () => {
    setRefreshing(true);
    try {
      const res = await fetch(
        `/api/org/${orgId}/competitions/${competition.id}/results`,
        { cache: "no-store" },
      );
      if (res.ok) {
        setAnalytics(await res.json());
        setLastUpdated(new Date());
        setError(null);
      }
    } catch {
      setError("Couldn't reach the server — retrying.");
    } finally {
      setRefreshing(false);
    }
  }, [orgId, competition.id]);

  // Realtime: attempts carry progress and submissions, participants carry joins.
  useEffect(() => {
    const supabase = createClient();

    const scheduleRefresh = () => {
      if (debounceRef.current) clearTimeout(debounceRef.current);
      debounceRef.current = setTimeout(refresh, REALTIME_DEBOUNCE_MS);
    };

    const channel = supabase
      .channel(`competition-live-${competition.id}`)
      .on(
        "postgres_changes",
        {
          event: "*",
          schema: "public",
          table: "competition_attempts",
          filter: `competition_id=eq.${competition.id}`,
        },
        scheduleRefresh,
      )
      .on(
        "postgres_changes",
        {
          event: "*",
          schema: "public",
          table: "competition_participants",
          filter: `competition_id=eq.${competition.id}`,
        },
        scheduleRefresh,
      )
      .subscribe((status) => setConnected(status === "SUBSCRIBED"));

    return () => {
      if (debounceRef.current) clearTimeout(debounceRef.current);
      supabase.removeChannel(channel);
    };
  }, [competition.id, refresh]);

  useEffect(() => {
    const poll = setInterval(refresh, POLL_INTERVAL_MS);
    const ticker = setInterval(() => setTick((t) => t + 1), 1000);
    return () => {
      clearInterval(poll);
      clearInterval(ticker);
    };
  }, [refresh]);

  const submitted = useMemo(
    () => results.filter((r) => r.status === "submitted"),
    [results],
  );
  const inProgress = useMemo(
    () =>
      [...results.filter((r) => r.status === "in_progress")]
        .sort((a, b) => (b.progress_percent ?? 0) - (a.progress_percent ?? 0)),
    [results],
  );
  const notStarted = useMemo(
    () => results.filter((r) => r.status === "joined" || r.status === "no_show"),
    [results],
  );

  const averageProgress = useMemo(() => {
    const active = results.filter((r) => r.status === "in_progress" || r.status === "submitted");
    if (active.length === 0) return 0;
    const total = active.reduce((sum, r) => sum + (r.progress_percent ?? 0), 0);
    return Math.round(total / active.length);
  }, [results]);

  // Anyone whose personal timer is nearly up: the one thing an invigilator
  // needs to see before it happens, not after.
  const runningOut = useMemo(
    () =>
      inProgress.filter((r) => {
        const remaining = competition.duration_seconds - elapsedSince(r.started_at);
        return remaining > 0 && remaining <= 300;
      }).length,
    [inProgress, competition.duration_seconds],
  );

  async function endCompetition() {
    if (!confirm("End this competition now? Students still answering will not be able to submit.")) {
      return;
    }
    setEnding(true);
    setError(null);
    try {
      const res = await fetch(`/api/org/${orgId}/competitions/${competition.id}/status`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ action: "end" }),
      });
      const payload = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(payload.error ?? "Could not end the competition");
      router.refresh();
      await refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not end the competition");
    } finally {
      setEnding(false);
    }
  }

  const isLive = competition.status === "live";

  return (
    <div className="space-y-5">
      {/* Connection + controls */}
      <div className="flex flex-wrap items-center gap-3">
        <div
          className={cn(
            "inline-flex items-center gap-2 px-3 py-1.5 rounded-xl text-xs font-medium",
            connected ? "bg-green-50 text-green-700" : "bg-amber-50 text-amber-700",
          )}
        >
          {connected ? (
            <>
              <span className="relative flex h-2 w-2">
                <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-success opacity-75" />
                <span className="relative inline-flex rounded-full h-2 w-2 bg-success" />
              </span>
              Live updates on
            </>
          ) : (
            <>
              <WifiOff className="w-3.5 h-3.5" />
              Reconnecting — refreshing every {POLL_INTERVAL_MS / 1000}s
            </>
          )}
        </div>

        <span className="text-xs text-gray-400">
          Updated {lastUpdated.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", second: "2-digit" })}
        </span>

        <button
          onClick={refresh}
          disabled={refreshing}
          className="inline-flex items-center gap-1.5 text-xs font-medium text-gray-600 hover:text-gray-900 disabled:opacity-50"
        >
          <RefreshCw className={cn("w-3.5 h-3.5", refreshing && "animate-spin")} />
          Refresh
        </button>

        <div className="flex-1" />

        {isLive && (
          <button
            onClick={endCompetition}
            disabled={ending}
            className="inline-flex items-center gap-2 border border-red-200 text-danger px-3 py-1.5 rounded-xl text-xs font-medium hover:bg-red-50 transition-colors disabled:opacity-50"
          >
            {ending ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <StopCircle className="w-3.5 h-3.5" />}
            End now
          </button>
        )}
      </div>

      {error && (
        <div className="card p-3 flex items-center gap-2 border-l-4 border-l-danger">
          <AlertTriangle className="w-4 h-4 text-danger flex-shrink-0" />
          <p className="text-sm text-gray-700">{error}</p>
        </div>
      )}

      {!isLive && (
        <div className="card p-4 flex items-start gap-3 border-l-4 border-l-gray-300">
          <Radio className="w-5 h-5 text-gray-400 flex-shrink-0 mt-0.5" />
          <div>
            <p className="text-sm font-semibold text-gray-900">
              This competition is {competition.status}, not live
            </p>
            <p className="text-xs text-gray-500 mt-0.5">
              {competition.status === "published" && competition.starts_at
                ? `It goes live automatically at ${new Date(competition.starts_at).toLocaleString("en-GB", {
                    day: "numeric", month: "short", hour: "2-digit", minute: "2-digit",
                  })}.`
                : competition.status === "ended"
                ? "See the full breakdown on the Results tab."
                : "Numbers below are whatever has been recorded so far."}
            </p>
          </div>
        </div>
      )}

      {/* Counts */}
      <div className="grid grid-cols-2 lg:grid-cols-5 gap-3">
        <StatTile label="Joined" value={overview.joined_count}
          hint={overview.roster_count > 0 ? `of ${overview.roster_count} invited` : "participants"}
          icon={Users} tone="info" />
        <StatTile label="Started" value={overview.started_count}
          hint={`${overview.joined_count - overview.started_count} yet to open`}
          icon={Activity} tone="warning" />
        <StatTile label="Submitted" value={overview.submitted_count}
          hint={`${overview.completion_rate ?? 0}% of those joined`}
          icon={CheckCircle2} tone="success" />
        <StatTile label="Still answering" value={overview.in_progress_count}
          hint={runningOut > 0 ? `${runningOut} in the last 5 min` : "in progress"}
          icon={Clock} tone={runningOut > 0 ? "danger" : "default"} />
        <StatTile label="Average progress" value={`${averageProgress}%`}
          hint={`of ${overview.question_count} questions`}
          icon={Activity} tone="purple" />
      </div>

      <div className="grid grid-cols-1 xl:grid-cols-2 gap-5">
        {/* Live leaderboard */}
        <div className="card p-0 overflow-hidden">
          <div className="px-5 py-4 border-b border-gray-100 flex items-center gap-2">
            <Medal className="w-4 h-4 text-primary" />
            <h2 className="text-sm font-bold text-gray-900">Leaderboard</h2>
            <span className="text-xs text-gray-400 ml-auto">{submitted.length} submitted</span>
          </div>
          {submitted.length === 0 ? (
            <EmptyState icon={Medal} title="No submissions yet"
              description="The leaderboard fills in as students finish." />
          ) : (
            <div className="divide-y divide-gray-50 max-h-[28rem] overflow-y-auto">
              {submitted.slice(0, 50).map((row) => (
                <div key={row.user_id ?? row.email} className="flex items-center gap-3 px-5 py-3">
                  <span
                    className={cn(
                      "w-7 h-7 rounded-lg flex items-center justify-center text-xs font-bold flex-shrink-0",
                      row.rank === 1 ? "bg-amber-100 text-amber-700"
                        : row.rank === 2 ? "bg-gray-200 text-gray-700"
                        : row.rank === 3 ? "bg-orange-100 text-orange-700"
                        : "bg-gray-50 text-gray-400",
                    )}
                  >
                    {row.rank}
                  </span>
                  <div className="min-w-0 flex-1">
                    <p className="text-sm font-medium text-gray-900 truncate">
                      {row.display_name || row.email || "Unknown"}
                    </p>
                    <p className="text-xs text-gray-400">
                      {clock(row.duration_seconds ?? 0)} taken
                    </p>
                  </div>
                  <div className="text-right flex-shrink-0">
                    <p className="text-sm font-bold text-gray-900">{row.percent}%</p>
                    <p className="text-xs text-gray-400">
                      {row.correct_count}/{row.total_questions}
                    </p>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>

        {/* In progress */}
        <div className="card p-0 overflow-hidden">
          <div className="px-5 py-4 border-b border-gray-100 flex items-center gap-2">
            <Clock className="w-4 h-4 text-warning" />
            <h2 className="text-sm font-bold text-gray-900">Still answering</h2>
            <span className="text-xs text-gray-400 ml-auto">{inProgress.length} in progress</span>
          </div>
          {inProgress.length === 0 ? (
            <EmptyState icon={CheckCircle2} title="Nobody is mid-quiz"
              description="Everyone who started has submitted." />
          ) : (
            <div className="divide-y divide-gray-50 max-h-[28rem] overflow-y-auto">
              {inProgress.map((row) => (
                <ProgressRow key={row.user_id ?? row.email} row={row}
                  durationSeconds={competition.duration_seconds} />
              ))}
            </div>
          )}
        </div>
      </div>

      {/* Not started / no shows */}
      <div className="card p-0 overflow-hidden">
        <div className="px-5 py-4 border-b border-gray-100 flex items-center gap-2">
          <AlertTriangle className="w-4 h-4 text-gray-400" />
          <h2 className="text-sm font-bold text-gray-900">Hasn&apos;t started</h2>
          <span className="text-xs text-gray-400 ml-auto">{notStarted.length} people</span>
        </div>
        {notStarted.length === 0 ? (
          <EmptyState icon={CheckCircle2} title="Everyone expected has started" />
        ) : (
          <div className="flex flex-wrap gap-2 p-5">
            {notStarted.map((row) => (
              <span
                key={row.user_id ?? row.roster_id ?? row.email}
                className="inline-flex items-center gap-2 bg-gray-50 border border-gray-100 rounded-xl px-3 py-1.5"
              >
                <span className="w-5 h-5 rounded-full bg-white flex items-center justify-center text-[10px] font-semibold text-gray-500">
                  {initials(row.display_name, row.email)}
                </span>
                <span className="text-xs text-gray-700">
                  {row.display_name || row.email}
                </span>
                <Badge variant={row.status === "joined" ? "warning" : "default"}>
                  {row.status === "joined" ? "joined" : "no show"}
                </Badge>
              </span>
            ))}
          </div>
        )}
      </div>

      {competition.status === "ended" && (
        <Link
          href={`/dashboard/org/${orgId}/competitions/${competition.id}/results`}
          className="inline-flex items-center gap-2 text-sm font-medium text-primary hover:underline"
        >
          See the full results breakdown →
        </Link>
      )}
    </div>
  );
}

function ProgressRow({
  row,
  durationSeconds,
}: {
  row: CompetitionResultRow;
  durationSeconds: number;
}) {
  const elapsed = elapsedSince(row.started_at);
  const remaining = Math.max(0, durationSeconds - elapsed);
  const urgent = remaining <= 300;
  const progress = row.progress_percent ?? 0;

  return (
    <div className="px-5 py-3">
      <div className="flex items-center gap-3">
        <div className="w-7 h-7 rounded-full bg-primary/10 flex items-center justify-center text-primary font-semibold text-[10px] flex-shrink-0">
          {initials(row.display_name, row.email)}
        </div>
        <div className="min-w-0 flex-1">
          <p className="text-sm font-medium text-gray-900 truncate">
            {row.display_name || row.email || "Unknown"}
          </p>
          <p className="text-xs text-gray-400">
            {row.answered_count} of {row.total_questions} answered
          </p>
        </div>
        <div className="text-right flex-shrink-0">
          <p className={cn("text-sm font-semibold", urgent ? "text-danger" : "text-gray-600")}>
            {remaining === 0 ? "time up" : clock(remaining)}
          </p>
          <p className="text-xs text-gray-400">left</p>
        </div>
      </div>
      <div className="h-1.5 bg-gray-100 rounded-full mt-2 overflow-hidden">
        <div
          className={cn("h-full rounded-full transition-all duration-500", urgent ? "bg-danger" : "bg-primary")}
          style={{ width: `${Math.min(100, progress)}%` }}
        />
      </div>
    </div>
  );
}
