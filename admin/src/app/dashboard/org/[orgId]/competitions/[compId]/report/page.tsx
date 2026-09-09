import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { ArrowLeft } from "lucide-react";
import { assertOrgRole } from "@/lib/org-auth";
import { createAdminClient } from "@/lib/supabase/server";
import { formatClock, loadCompetitionAnalytics } from "@/lib/competition-analytics";
import type { Organization } from "@/types/database";
import PrintButton from "./PrintButton";

export const dynamic = "force-dynamic";

const OPTION_LABELS = ["A", "B", "C", "D"];

function when(iso: string | null) {
  if (!iso) return "—";
  return new Date(iso).toLocaleString("en-GB", {
    day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit",
  });
}

function pct(value: number | null) {
  return value === null || value === undefined ? "—" : `${value}%`;
}

/**
 * The PDF deliverable: one self-contained document an org can file, email to a
 * department head, or hand to an external examiner. Deliberately plain — no
 * charts library, no interactivity — because every element here has to survive
 * the browser's print renderer.
 */
export default async function CompetitionReportPage({
  params,
}: {
  params: Promise<{ orgId: string; compId: string }>;
}) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) redirect("/no-access");

  const analytics = await loadCompetitionAnalytics(orgId, compId);
  if (!analytics) notFound();

  const supabase = createAdminClient();
  const { data: orgRow } = await supabase
    .from("organizations").select("name, logo_url").eq("id", orgId).single();
  const org = orgRow as Pick<Organization, "name" | "logo_url"> | null;

  const { competition, overview, results, questions, distribution } = analytics;
  const submitted = results.filter((r) => r.status === "submitted");
  const maxBucket = Math.max(1, ...distribution.map((b) => b.participant_count));

  const summary: [string, string][] = [
    ["Questions", String(overview.question_count)],
    ["Time limit", competition.seconds_per_question
      ? `${competition.seconds_per_question}s per question (${Math.round(competition.duration_seconds / 60)} min total)`
      : `${Math.round(competition.duration_seconds / 60)} minutes for the whole quiz`],
    ["On the roster", overview.roster_count > 0 ? String(overview.roster_count) : "No roster uploaded"],
    ["Participants", String(overview.joined_count)],
    ["Submitted", `${overview.submitted_count} (${pct(overview.completion_rate)} completion)`],
    ["Did not finish", String(overview.in_progress_count)],
    ["Never joined", String(overview.no_show_count)],
    ["Average score", overview.average_score === null
      ? "—"
      : `${overview.average_score} / ${overview.question_count} (${pct(overview.average_percent)})`],
    ["Median score", pct(overview.median_percent)],
    ["Highest / lowest", overview.highest_score === null
      ? "—"
      : `${overview.highest_score} / ${overview.lowest_score}`],
    ["Scored 50% or more", `${overview.pass_count} (${pct(overview.pass_rate)})`],
    ["Average time taken", formatClock(overview.average_duration_sec) || "—"],
    ["First submission", when(overview.first_submission_at)],
    ["Last submission", when(overview.last_submission_at)],
  ];

  return (
    <div className="max-w-4xl mx-auto space-y-8 bg-white">
      {/* Screen-only controls */}
      <div className="no-print flex items-center gap-3">
        <Link
          href={`/dashboard/org/${orgId}/competitions/${compId}/results`}
          className="w-9 h-9 rounded-xl bg-white border border-gray-200 flex items-center justify-center hover:bg-gray-50 transition-colors"
          aria-label="Back to results"
        >
          <ArrowLeft className="w-4 h-4 text-gray-600" />
        </Link>
        <p className="text-sm text-gray-500 flex-1">
          Choose &ldquo;Save as PDF&rdquo; as the destination in the print dialog.
        </p>
        <PrintButton />
      </div>

      {/* Letterhead */}
      <div className="border-b-2 border-gray-900 pb-5">
        <div className="flex items-start justify-between gap-4">
          <div>
            <p className="text-xs uppercase tracking-widest text-gray-500 font-semibold">
              {org?.name ?? "Organisation"}
            </p>
            <h1 className="text-2xl font-bold text-gray-900 mt-1">{competition.title}</h1>
            <p className="text-sm text-gray-500 mt-1">Competition results report</p>
          </div>
          <div className="text-right text-xs text-gray-500 leading-relaxed flex-shrink-0">
            <p>Generated {when(new Date().toISOString())}</p>
            <p className="capitalize">Status: {competition.status}</p>
            {competition.starts_at && <p>Started {when(competition.starts_at)}</p>}
            {competition.ends_at && <p>Ended {when(competition.ends_at)}</p>}
          </div>
        </div>
        {competition.description && (
          <p className="text-sm text-gray-600 mt-3">{competition.description}</p>
        )}
      </div>

      {/* Summary */}
      <section className="print-keep">
        <h2 className="text-sm font-bold text-gray-900 uppercase tracking-wide mb-3">Summary</h2>
        <table className="w-full text-sm">
          <tbody>
            {summary.map(([label, value], index) => (
              <tr key={label} className={index % 2 ? "bg-gray-50" : ""}>
                <td className="py-2 px-3 text-gray-500 w-1/2">{label}</td>
                <td className="py-2 px-3 text-gray-900 font-medium">{value}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {/* Distribution — plain bars so the print renderer can't mangle it */}
      {overview.submitted_count > 0 && (
        <section className="print-keep">
          <h2 className="text-sm font-bold text-gray-900 uppercase tracking-wide mb-3">
            Score distribution
          </h2>
          <div className="space-y-1.5">
            {distribution.map((bucket) => (
              <div key={bucket.bucket} className="flex items-center gap-3 text-xs">
                <span className="w-16 text-right text-gray-500 flex-shrink-0">{bucket.label}</span>
                <div className="flex-1 bg-gray-100 h-4 rounded">
                  <div
                    className="h-4 bg-gray-800 rounded"
                    style={{ width: `${(bucket.participant_count / maxBucket) * 100}%` }}
                  />
                </div>
                <span className="w-8 text-gray-700 font-medium flex-shrink-0">
                  {bucket.participant_count}
                </span>
              </div>
            ))}
          </div>
        </section>
      )}

      {/* Participants */}
      <section className="print-break">
        <h2 className="text-sm font-bold text-gray-900 uppercase tracking-wide mb-3">
          Participants ({results.length})
        </h2>
        <table className="w-full text-xs border-collapse">
          <thead>
            <tr className="border-y border-gray-300 bg-gray-50">
              <th className="text-left py-2 px-2 font-semibold text-gray-700 w-10">#</th>
              <th className="text-left py-2 px-2 font-semibold text-gray-700">Name</th>
              <th className="text-left py-2 px-2 font-semibold text-gray-700">Email</th>
              <th className="text-left py-2 px-2 font-semibold text-gray-700">ID</th>
              <th className="text-left py-2 px-2 font-semibold text-gray-700">Status</th>
              <th className="text-right py-2 px-2 font-semibold text-gray-700">Score</th>
              <th className="text-right py-2 px-2 font-semibold text-gray-700">%</th>
              <th className="text-right py-2 px-2 font-semibold text-gray-700">Time</th>
            </tr>
          </thead>
          <tbody>
            {results.map((row, index) => (
              <tr
                key={row.user_id ?? row.roster_id ?? row.email ?? index}
                className={index % 2 ? "bg-gray-50" : ""}
              >
                <td className="py-1.5 px-2 text-gray-500">{row.rank ?? "—"}</td>
                <td className="py-1.5 px-2 text-gray-900">{row.display_name ?? "—"}</td>
                <td className="py-1.5 px-2 text-gray-500">{row.email ?? "—"}</td>
                <td className="py-1.5 px-2 text-gray-500">{row.external_id ?? "—"}</td>
                <td className="py-1.5 px-2 text-gray-500 capitalize">
                  {row.status.replace("_", " ")}
                </td>
                <td className="py-1.5 px-2 text-right text-gray-900">
                  {row.status === "submitted" ? `${row.correct_count}/${row.total_questions}` : "—"}
                </td>
                <td className="py-1.5 px-2 text-right font-medium text-gray-900">
                  {pct(row.percent)}
                </td>
                <td className="py-1.5 px-2 text-right text-gray-500">
                  {formatClock(row.duration_seconds) || "—"}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        {submitted.length === 0 && (
          <p className="text-xs text-gray-400 mt-3">No submissions were recorded.</p>
        )}
      </section>

      {/* Question analysis */}
      <section className="print-break">
        <h2 className="text-sm font-bold text-gray-900 uppercase tracking-wide mb-1">
          Question analysis
        </h2>
        <p className="text-xs text-gray-500 mb-4">
          Percentages are of the students who answered that question. Option
          counts show where the incorrect answers went.
        </p>

        <div className="space-y-4">
          {questions.map((q) => {
            const counts = q.option_counts ?? [0, 0, 0, 0];
            // See migration 083: pre-081 answers on a client-shuffled
            // competition name a position, not an option, so they are scored
            // but not attributed. Share is against what was attributable.
            const attributed = counts.reduce((sum, n) => sum + n, 0);
            return (
              <div key={q.question_id} className="print-keep border-b border-gray-100 pb-4">
                <div className="flex items-start justify-between gap-4">
                  <p className="text-sm text-gray-900 flex-1">
                    <span className="text-gray-400 font-medium">Q{q.display_order + 1}.</span>{" "}
                    {q.question_text}
                  </p>
                  <span className="text-sm font-bold text-gray-900 flex-shrink-0">
                    {pct(q.percent_correct)} correct
                  </span>
                </div>
                <p className="text-xs text-gray-400 mt-1">
                  {q.respondents} answered
                  {q.timed_out_count > 0 ? ` · ${q.timed_out_count} ran out of time` : ""}
                  {q.skipped_count > 0 ? ` · ${q.skipped_count} never reached it` : ""}
                  {q.topic ? ` · ${q.topic}` : ""} · {q.difficulty}
                  {q.avg_time_ms > 0 ? ` · ~${(q.avg_time_ms / 1000).toFixed(1)}s each` : ""}
                </p>
                <table className="w-full text-xs mt-2">
                  <tbody>
                    {(q.options ?? []).map((option, index) => {
                      const isCorrect = index === q.correct_option;
                      return (
                        <tr key={index}>
                          <td className="py-1 w-6 font-semibold text-gray-700">
                            {OPTION_LABELS[index]}
                          </td>
                          <td className={`py-1 ${isCorrect ? "text-gray-900 font-medium" : "text-gray-500"}`}>
                            {option}
                            {isCorrect && <span className="ml-2 text-[10px] uppercase tracking-wide">correct</span>}
                          </td>
                          <td className="py-1 text-right text-gray-500 w-24">
                            {counts[index] ?? 0} picked
                            {attributed > 0 &&
                              ` (${Math.round(((counts[index] ?? 0) / attributed) * 100)}%)`}
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            );
          })}
        </div>
      </section>

      <p className="text-[10px] text-gray-400 border-t border-gray-200 pt-3">
        Generated by ExamSaver for {org?.name ?? "this organisation"}. Scores are
        recomputed from the recorded answers at the time of generation.
      </p>
    </div>
  );
}
