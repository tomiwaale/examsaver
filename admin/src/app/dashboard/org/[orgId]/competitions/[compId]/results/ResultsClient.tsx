"use client";

import { useMemo, useState } from "react";
import Link from "next/link";
import {
  Award, BarChart3, CheckCircle2, Clock, Download, FileText, Filter, ListChecks,
  Percent, Search, TrendingDown, Users, XCircle,
} from "lucide-react";
import {
  Bar, BarChart, Cell, ResponsiveContainer, Tooltip, XAxis, YAxis,
} from "recharts";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { cn } from "@/lib/utils";
import type {
  CompetitionAnalytics, CompetitionQuestionStat, CompetitionResultRow, ParticipantStatus,
} from "@/types/database";

const OPTION_LABELS = ["A", "B", "C", "D"];

const STATUS_BADGE: Record<
  ParticipantStatus,
  { label: string; variant: "success" | "info" | "warning" | "default" }
> = {
  submitted: { label: "Submitted", variant: "success" },
  in_progress: { label: "In progress", variant: "info" },
  joined: { label: "Never started", variant: "warning" },
  no_show: { label: "No show", variant: "default" },
};

function clock(seconds: number | null) {
  if (seconds === null || seconds === undefined) return "—";
  const m = Math.floor(seconds / 60);
  return `${m}:${String(seconds % 60).padStart(2, "0")}`;
}

function initials(name: string | null, email: string | null) {
  const source = (name || email || "?").trim();
  return source.slice(0, 1).toUpperCase();
}

/** Green above 70%, amber 40–70, red below — the same scale across the page. */
function scoreTone(percent: number | null) {
  if (percent === null) return "text-gray-400";
  if (percent >= 70) return "text-success";
  if (percent >= 40) return "text-warning";
  return "text-danger";
}

function barColour(percent: number | null) {
  if (percent === null) return "#9ca3af";
  if (percent >= 70) return "#10B981";
  if (percent >= 40) return "#F59E0B";
  return "#EF4444";
}

type Tab = "participants" | "questions" | "distribution";

interface Props {
  orgId: string;
  analytics: CompetitionAnalytics;
}

export default function ResultsClient({ orgId, analytics }: Props) {
  const { competition, overview, results, questions, distribution } = analytics;
  const [tab, setTab] = useState<Tab>("participants");
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState<ParticipantStatus | "all">("all");
  const [onlyHard, setOnlyHard] = useState(false);

  const exportBase = `/api/org/${orgId}/competitions/${competition.id}/results/export`;

  const filteredResults = useMemo(() => {
    const term = search.trim().toLowerCase();
    return results.filter((row) => {
      if (statusFilter !== "all" && row.status !== statusFilter) return false;
      if (!term) return true;
      return [row.display_name, row.email, row.external_id]
        .some((value) => value?.toLowerCase().includes(term));
    });
  }, [results, search, statusFilter]);

  // "87% got Q7 wrong" — the questions worth rewriting, hardest first.
  const hardestQuestions = useMemo(
    () =>
      [...questions]
        .filter((q) => q.respondents > 0 && q.percent_correct !== null)
        .sort((a, b) => (a.percent_correct ?? 0) - (b.percent_correct ?? 0))
        .slice(0, 3),
    [questions],
  );

  const visibleQuestions = useMemo(
    () =>
      onlyHard
        ? questions.filter((q) => q.percent_correct !== null && q.percent_correct < 50)
        : questions,
    [questions, onlyHard],
  );

  const distributionData = distribution.map((bucket) => ({
    label: bucket.label,
    count: bucket.participant_count,
    midpoint: (bucket.lower_percent + bucket.upper_percent) / 2,
  }));

  const nobodyHasFinished = overview.submitted_count === 0;

  return (
    <div className="space-y-6">
      {/* Headline numbers */}
      <div className="grid grid-cols-2 lg:grid-cols-4 xl:grid-cols-7 gap-3">
        <StatTile
          label="Participants" value={overview.joined_count}
          hint={overview.roster_count > 0 ? `of ${overview.roster_count} invited` : "joined"}
          icon={Users} tone="info"
        />
        <StatTile
          label="Submitted" value={overview.submitted_count}
          hint={`${overview.completion_rate ?? 0}% completion`}
          icon={CheckCircle2} tone="success"
        />
        <StatTile
          label="In progress" value={overview.in_progress_count}
          hint="still answering" icon={Clock} tone="warning"
        />
        <StatTile
          label="No shows" value={overview.no_show_count}
          hint={overview.roster_count > 0 ? "invited, never joined" : "no roster uploaded"}
          icon={XCircle} tone="danger"
        />
        <StatTile
          label="Average" value={overview.average_percent === null ? "—" : `${overview.average_percent}%`}
          hint={overview.average_score === null ? "no submissions" : `${overview.average_score} of ${overview.question_count}`}
          icon={Percent} tone="purple"
        />
        <StatTile
          label="Median" value={overview.median_percent === null ? "—" : `${overview.median_percent}%`}
          hint={overview.pass_rate === null ? "—" : `${overview.pass_rate}% scored 50%+`}
          icon={BarChart3} tone="info"
        />
        <StatTile
          label="Avg time" value={clock(overview.average_duration_sec)}
          hint={`limit ${Math.round(competition.duration_seconds / 60)} min`}
          icon={Clock} tone="default"
        />
      </div>

      {/* Exports */}
      <div className="flex flex-wrap items-center gap-2">
        <a
          href={`${exportBase}?type=participants`}
          className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
        >
          <Download className="w-4 h-4" /> Results CSV
        </a>
        <a
          href={`${exportBase}?type=questions`}
          className="inline-flex items-center gap-2 border border-gray-200 bg-white text-gray-700 px-4 py-2 rounded-xl text-sm font-medium hover:bg-gray-50 transition-colors"
        >
          <Download className="w-4 h-4" /> Question analysis CSV
        </a>
        <Link
          href={`/dashboard/org/${orgId}/competitions/${competition.id}/report`}
          target="_blank"
          className="inline-flex items-center gap-2 border border-gray-200 bg-white text-gray-700 px-4 py-2 rounded-xl text-sm font-medium hover:bg-gray-50 transition-colors"
        >
          <FileText className="w-4 h-4" /> Printable report (PDF)
        </Link>
      </div>

      {nobodyHasFinished && (
        <div className="card p-4 flex items-start gap-3 border-l-4 border-l-warning">
          <Clock className="w-5 h-5 text-warning flex-shrink-0 mt-0.5" />
          <div>
            <p className="text-sm font-semibold text-gray-900">No submissions yet</p>
            <p className="text-xs text-gray-500 mt-0.5">
              Scores, the distribution and per-question difficulty fill in as students submit.
              {competition.status === "live" && (
                <>
                  {" "}
                  <Link
                    href={`/dashboard/org/${orgId}/competitions/${competition.id}/live`}
                    className="text-primary font-medium hover:underline"
                  >
                    Watch it live
                  </Link>{" "}
                  while it runs.
                </>
              )}
            </p>
          </div>
        </div>
      )}

      {/* Hardest questions — the single most actionable read on this page */}
      {hardestQuestions.length > 0 && (
        <div className="card p-5">
          <div className="flex items-center gap-2 mb-4">
            <TrendingDown className="w-4 h-4 text-danger" />
            <h2 className="text-sm font-bold text-gray-900">Questions students struggled with most</h2>
          </div>
          <div className="space-y-3">
            {hardestQuestions.map((q) => {
              const wrongPercent = Math.round(100 - (q.percent_correct ?? 0));
              return (
                <div key={q.question_id} className="flex items-start gap-3">
                  <div className="w-12 flex-shrink-0 text-right">
                    <span className="text-lg font-bold text-danger">{wrongPercent}%</span>
                  </div>
                  <div className="min-w-0 flex-1">
                    <p className="text-sm text-gray-900 line-clamp-2">
                      <span className="text-gray-400 font-medium">Q{q.display_order + 1}.</span>{" "}
                      {q.question_text}
                    </p>
                    <p className="text-xs text-gray-400 mt-0.5">
                      got it wrong · correct answer was{" "}
                      <span className="font-semibold text-gray-600">
                        {OPTION_LABELS[q.correct_option]}
                      </span>
                      {q.topic ? ` · ${q.topic}` : ""}
                    </p>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* Tabs */}
      <div className="flex gap-1 border-b border-gray-100">
        {([
          { id: "participants", label: `Participants (${results.length})`, icon: Users },
          { id: "questions", label: `Question breakdown (${questions.length})`, icon: ListChecks },
          { id: "distribution", label: "Score distribution", icon: BarChart3 },
        ] as { id: Tab; label: string; icon: React.ElementType }[]).map(({ id, label, icon: Icon }) => (
          <button
            key={id}
            onClick={() => setTab(id)}
            className={cn(
              "flex items-center gap-2 px-4 py-2.5 text-sm font-medium border-b-2 transition-all -mb-px whitespace-nowrap",
              tab === id ? "border-primary text-primary" : "border-transparent text-gray-500 hover:text-gray-800",
            )}
          >
            <Icon className="w-4 h-4" />
            {label}
          </button>
        ))}
      </div>

      {/* ── Participants ── */}
      {tab === "participants" && (
        <div className="space-y-3">
          <div className="flex flex-wrap items-center gap-2">
            <div className="relative flex-1 min-w-[200px]">
              <Search className="w-4 h-4 text-gray-400 absolute left-3 top-1/2 -translate-y-1/2" />
              <input
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Search name, email or ID"
                className="input pl-9"
              />
            </div>
            <div className="flex items-center gap-1 flex-wrap">
              {(["all", "submitted", "in_progress", "joined", "no_show"] as const).map((value) => {
                const count = value === "all"
                  ? results.length
                  : results.filter((r) => r.status === value).length;
                return (
                  <button
                    key={value}
                    onClick={() => setStatusFilter(value)}
                    className={cn(
                      "px-3 py-1.5 rounded-lg text-xs font-medium transition-colors",
                      statusFilter === value
                        ? "bg-primary text-white"
                        : "bg-white border border-gray-200 text-gray-600 hover:bg-gray-50",
                    )}
                  >
                    {value === "all" ? "All" : STATUS_BADGE[value].label} ({count})
                  </button>
                );
              })}
            </div>
          </div>

          <div className="card overflow-hidden p-0">
            {filteredResults.length === 0 ? (
              <EmptyState
                icon={Users}
                title={results.length === 0 ? "Nobody has joined yet" : "No one matches that filter"}
                description={
                  results.length === 0
                    ? "Upload a roster and send invites, or share the join code with your students."
                    : undefined
                }
              />
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b border-gray-100 bg-gray-50">
                      <th className="text-left px-4 py-3 font-semibold text-gray-600 w-14">#</th>
                      <th className="text-left px-4 py-3 font-semibold text-gray-600">Student</th>
                      <th className="text-left px-4 py-3 font-semibold text-gray-600">Status</th>
                      <th className="text-right px-4 py-3 font-semibold text-gray-600">Score</th>
                      <th className="text-right px-4 py-3 font-semibold text-gray-600 hidden sm:table-cell">Answered</th>
                      <th className="text-right px-4 py-3 font-semibold text-gray-600 hidden md:table-cell">Time</th>
                      <th className="text-right px-4 py-3 font-semibold text-gray-600 hidden lg:table-cell">Submitted</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-gray-50">
                    {filteredResults.map((row) => (
                      <ParticipantRow key={row.user_id ?? row.roster_id ?? row.email} row={row} />
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </div>
      )}

      {/* ── Question breakdown ── */}
      {tab === "questions" && (
        <div className="space-y-3">
          <button
            onClick={() => setOnlyHard((v) => !v)}
            className={cn(
              "inline-flex items-center gap-2 px-3 py-1.5 rounded-lg text-xs font-medium transition-colors",
              onlyHard
                ? "bg-danger text-white"
                : "bg-white border border-gray-200 text-gray-600 hover:bg-gray-50",
            )}
          >
            <Filter className="w-3.5 h-3.5" />
            Only questions under 50% correct
          </button>

          {visibleQuestions.length === 0 ? (
            <div className="card">
              <EmptyState
                icon={Award}
                title={onlyHard ? "No question fell below 50%" : "No questions yet"}
                description={onlyHard ? "Every question was answered correctly by at least half the students." : undefined}
              />
            </div>
          ) : (
            <div className="space-y-3">
              {visibleQuestions.map((q) => <QuestionCard key={q.question_id} stat={q} />)}
            </div>
          )}
        </div>
      )}

      {/* ── Distribution ── */}
      {tab === "distribution" && (
        <div className="card p-5">
          <h2 className="text-sm font-bold text-gray-900 mb-1">How the scores spread</h2>
          <p className="text-xs text-gray-400 mb-5">
            {overview.submitted_count} submitted · average {overview.average_percent ?? 0}% · median{" "}
            {overview.median_percent ?? 0}%
          </p>

          {overview.submitted_count === 0 ? (
            <EmptyState icon={BarChart3} title="No submissions to chart yet" />
          ) : (
            <div className="h-72">
              <ResponsiveContainer width="100%" height="100%">
                <BarChart data={distributionData} margin={{ top: 8, right: 8, bottom: 8, left: -16 }}>
                  <XAxis
                    dataKey="label" tickLine={false} axisLine={false}
                    tick={{ fontSize: 11, fill: "#9ca3af" }} interval={0} angle={-35}
                    textAnchor="end" height={54}
                  />
                  <YAxis
                    allowDecimals={false} tickLine={false} axisLine={false}
                    tick={{ fontSize: 11, fill: "#9ca3af" }}
                  />
                  <Tooltip
                    cursor={{ fill: "rgba(45,49,134,0.05)" }}
                    contentStyle={{
                      borderRadius: 12, border: "1px solid #e5e7eb",
                      fontSize: 12, boxShadow: "0 4px 12px rgba(0,0,0,0.06)",
                    }}
                    formatter={(value: number) => [
                      `${value} student${value === 1 ? "" : "s"}`,
                      "Scored in range",
                    ]}
                  />
                  <Bar dataKey="count" radius={[6, 6, 0, 0]}>
                    {distributionData.map((entry) => (
                      <Cell key={entry.label} fill={barColour(entry.midpoint)} />
                    ))}
                  </Bar>
                </BarChart>
              </ResponsiveContainer>
            </div>
          )}
        </div>
      )}
    </div>
  );
}

// ── Row + card ───────────────────────────────────────────────────────────────

function ParticipantRow({ row }: { row: CompetitionResultRow }) {
  const badge = STATUS_BADGE[row.status];
  const scored = row.status === "submitted";

  return (
    <tr className="hover:bg-gray-50">
      <td className="px-4 py-3 text-gray-400 font-medium">
        {row.rank ? `#${row.rank}` : "—"}
      </td>
      <td className="px-4 py-3">
        <div className="flex items-center gap-3 min-w-0">
          <div className="w-8 h-8 rounded-full bg-primary/10 flex items-center justify-center text-primary font-semibold text-xs flex-shrink-0">
            {initials(row.display_name, row.email)}
          </div>
          <div className="min-w-0">
            <p className="font-medium text-gray-900 truncate">
              {row.display_name || row.email || "Unknown"}
            </p>
            <p className="text-xs text-gray-400 truncate">
              {row.email}
              {row.external_id ? ` · ${row.external_id}` : ""}
            </p>
          </div>
        </div>
      </td>
      <td className="px-4 py-3">
        <Badge variant={badge.variant}>{badge.label}</Badge>
      </td>
      <td className="px-4 py-3 text-right">
        {scored ? (
          <div>
            <span className={cn("font-bold", scoreTone(row.percent))}>{row.percent}%</span>
            <span className="text-xs text-gray-400 ml-1.5">
              {row.correct_count}/{row.total_questions}
            </span>
          </div>
        ) : (
          <span className="text-gray-300">—</span>
        )}
      </td>
      <td className="px-4 py-3 text-right text-gray-500 hidden sm:table-cell">
        {row.status === "no_show" ? (
          "—"
        ) : (
          <>
            {row.answered_count}/{row.total_questions}
            {row.timed_out_count > 0 && (
              <span className="block text-xs text-warning">
                {row.timed_out_count} timed out
              </span>
            )}
          </>
        )}
      </td>
      <td className="px-4 py-3 text-right text-gray-500 hidden md:table-cell">
        {clock(row.duration_seconds)}
      </td>
      <td className="px-4 py-3 text-right text-gray-400 text-xs hidden lg:table-cell">
        {row.submitted_at
          ? new Date(row.submitted_at).toLocaleString("en-GB", {
              day: "numeric", month: "short", hour: "2-digit", minute: "2-digit",
            })
          : "—"}
      </td>
    </tr>
  );
}

function QuestionCard({ stat }: { stat: CompetitionQuestionStat }) {
  const percent = stat.percent_correct;
  const counts = stat.option_counts ?? [0, 0, 0, 0];
  const maxCount = Math.max(1, ...counts);
  // Answers from before server-side grading, on a competition that shuffled
  // options in the app, name a position rather than an option and are left out
  // of the tally (migration 083). Share is against what was attributable, so
  // the bars still add up.
  const attributed = counts.reduce((sum, n) => sum + n, 0);
  const unattributed = Math.max(0, stat.respondents - attributed);

  return (
    <div className="card p-5">
      <div className="flex items-start gap-4">
        <div className="flex-1 min-w-0">
          <p className="text-sm text-gray-900">
            <span className="text-gray-400 font-medium">Q{stat.display_order + 1}.</span>{" "}
            {stat.question_text}
          </p>
          <div className="flex items-center gap-2 mt-2 flex-wrap">
            {stat.topic && <Badge variant="default">{stat.topic}</Badge>}
            <Badge variant={stat.difficulty === "hard" ? "danger" : stat.difficulty === "easy" ? "success" : "warning"}>
              {stat.difficulty}
            </Badge>
            <span className="text-xs text-gray-400">
              {stat.respondents} answered
              {stat.timed_out_count > 0 ? ` · ${stat.timed_out_count} ran out of time` : ""}
              {stat.skipped_count > 0 ? ` · ${stat.skipped_count} never reached it` : ""}
              {stat.avg_time_ms > 0 ? ` · ~${(stat.avg_time_ms / 1000).toFixed(1)}s each` : ""}
            </span>
          </div>
        </div>
        <div className="text-right flex-shrink-0">
          <p className={cn("text-2xl font-bold leading-none", scoreTone(percent))}>
            {percent === null ? "—" : `${percent}%`}
          </p>
          <p className="text-xs text-gray-400 mt-1">correct</p>
        </div>
      </div>

      {/* Which distractor pulled them away */}
      <div className="mt-4 space-y-1.5">
        {(stat.options ?? []).map((option, index) => {
          const count = counts[index] ?? 0;
          const isCorrect = index === stat.correct_option;
          const share = attributed > 0 ? Math.round((count / attributed) * 100) : 0;

          return (
            <div key={index} className="flex items-center gap-3">
              <span
                className={cn(
                  "w-5 h-5 rounded-md flex items-center justify-center text-[10px] font-bold flex-shrink-0",
                  isCorrect ? "bg-success text-white" : "bg-gray-100 text-gray-500",
                )}
              >
                {OPTION_LABELS[index]}
              </span>
              <div className="flex-1 min-w-0">
                <div className="flex items-center gap-2">
                  <p className={cn("text-xs truncate", isCorrect ? "text-gray-900 font-medium" : "text-gray-500")}>
                    {option}
                  </p>
                  <span className="text-xs text-gray-400 ml-auto flex-shrink-0">
                    {count} · {share}%
                  </span>
                </div>
                <div className="h-1.5 bg-gray-100 rounded-full mt-1 overflow-hidden">
                  <div
                    className={cn("h-full rounded-full", isCorrect ? "bg-success" : "bg-gray-300")}
                    style={{ width: `${(count / maxCount) * 100}%` }}
                  />
                </div>
              </div>
            </div>
          );
        })}
      </div>

      {unattributed > 0 && (
        <p className="text-xs text-gray-400 mt-3">
          {unattributed} of these {stat.respondents} answers predate server-side
          grading, when options were shuffled in the app and the order was never
          recorded. They count towards the score above, but can&apos;t be traced
          to a specific option.
        </p>
      )}
    </div>
  );
}
