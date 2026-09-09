import { createAdminClient } from "@/lib/supabase/server";
import type {
  Competition,
  CompetitionAnalytics,
  CompetitionOverview,
  CompetitionQuestionStat,
  CompetitionResultRow,
  ScoreDistributionBucket,
} from "@/types/database";

/** Zeroed overview for a competition nobody has touched yet. */
const EMPTY_OVERVIEW: CompetitionOverview = {
  question_count: 0,
  roster_count: 0,
  joined_count: 0,
  started_count: 0,
  submitted_count: 0,
  in_progress_count: 0,
  no_show_count: 0,
  completion_rate: 0,
  turnout_rate: null,
  average_score: null,
  average_percent: null,
  median_percent: null,
  highest_score: null,
  lowest_score: null,
  pass_count: 0,
  pass_rate: null,
  average_duration_sec: null,
  first_submission_at: null,
  last_submission_at: null,
};

/**
 * Loads every analytics view of one competition in a single round of RPCs.
 *
 * Callers must have already established that the requester may see this org —
 * these run on the service-role client, which the RPCs treat as pre-authorised
 * (see is_service_context() in migration 080).
 *
 * Returns null when the competition doesn't belong to this org, so a caller
 * can't read another org's numbers by guessing a competition id.
 */
export async function loadCompetitionAnalytics(
  orgId: string,
  compId: string,
): Promise<CompetitionAnalytics | null> {
  const supabase = createAdminClient();

  const { data: competition } = await supabase
    .from("competition_summary")
    .select("*")
    .eq("id", compId)
    .eq("org_id", orgId)
    .single();

  if (!competition) return null;

  const [overview, results, questions, distribution] = await Promise.all([
    supabase.rpc("get_competition_overview", { _comp_id: compId }),
    supabase.rpc("get_competition_results", { _comp_id: compId }),
    supabase.rpc("get_competition_question_stats", { _comp_id: compId }),
    supabase.rpc("get_competition_score_distribution", { _comp_id: compId, _buckets: 10 }),
  ]);

  for (const call of [overview, results, questions, distribution]) {
    if (call.error) throw new Error(call.error.message);
  }

  // get_competition_overview is a single-row set-returning function.
  const overviewRow = (overview.data as CompetitionOverview[] | null)?.[0] ?? EMPTY_OVERVIEW;

  return {
    competition: competition as Competition,
    overview: overviewRow,
    results: (results.data ?? []) as CompetitionResultRow[],
    questions: (questions.data ?? []) as CompetitionQuestionStat[],
    distribution: (distribution.data ?? []) as ScoreDistributionBucket[],
  };
}

const STATUS_LABEL: Record<string, string> = {
  submitted: "Submitted",
  in_progress: "In progress",
  joined: "Joined, not started",
  no_show: "No show",
};

/**
 * Escapes one CSV field.
 *
 * The leading-quote guard matters: a value starting with =, +, - or @ is
 * executed as a formula by Excel and Sheets when the file is opened, so a
 * display name like "=cmd|..." in an uploaded roster would otherwise become a
 * live payload in whatever the org opens the export with.
 */
export function csvCell(value: unknown): string {
  if (value === null || value === undefined) return "";
  const text = String(value);
  const risky = /^[=+\-@\t\r]/.test(text);
  const escaped = (risky ? `'${text}` : text).replace(/"/g, '""');
  return /[",\n\r]/.test(escaped) ? `"${escaped}"` : escaped;
}

export function resultsToCsv(
  competition: Competition,
  rows: CompetitionResultRow[],
): string {
  const header = [
    "Rank",
    "Name",
    "Email",
    "ID",
    "Status",
    "Score",
    "Total questions",
    "Percent",
    "Answered",
    "Timed out",
    "Joined at",
    "Started at",
    "Submitted at",
    "Time taken (mm:ss)",
  ];

  const body = rows.map((row) =>
    [
      row.rank ?? "",
      row.display_name ?? "",
      row.email ?? "",
      row.external_id ?? "",
      STATUS_LABEL[row.status] ?? row.status,
      row.status === "no_show" || row.status === "joined" ? "" : row.correct_count,
      row.total_questions,
      row.percent === null ? "" : `${row.percent}%`,
      row.status === "no_show" ? "" : row.answered_count,
      row.status === "no_show" ? "" : row.timed_out_count,
      row.joined_at ?? "",
      row.started_at ?? "",
      row.submitted_at ?? "",
      formatClock(row.duration_seconds),
    ].map(csvCell).join(",")
  );

  // Excel only reads a UTF-8 CSV as UTF-8 when it starts with a BOM; without
  // one, a name like "Adéọlá" arrives mangled.
  return "﻿" + [header.map(csvCell).join(","), ...body].join("\r\n") + "\r\n";
}

export function questionStatsToCsv(rows: CompetitionQuestionStat[]): string {
  const header = [
    "#",
    "Question",
    "Topic",
    "Difficulty",
    "Correct answer",
    "Respondents",
    "Correct",
    "Incorrect",
    "Timed out",
    "Never reached",
    "% correct",
    "Avg time (s)",
    "Picked A",
    "Picked B",
    "Picked C",
    "Picked D",
  ];

  const body = rows.map((row, index) =>
    [
      index + 1,
      row.question_text,
      row.topic ?? "",
      row.difficulty,
      ["A", "B", "C", "D"][row.correct_option] ?? "",
      row.respondents,
      row.correct_count,
      row.incorrect_count,
      row.timed_out_count,
      row.skipped_count,
      row.percent_correct === null ? "" : `${row.percent_correct}%`,
      row.avg_time_ms ? (row.avg_time_ms / 1000).toFixed(1) : "",
      ...(row.option_counts ?? [0, 0, 0, 0]),
    ].map(csvCell).join(",")
  );

  return "﻿" + [header.map(csvCell).join(","), ...body].join("\r\n") + "\r\n";
}

export function formatClock(seconds: number | null | undefined): string {
  if (seconds === null || seconds === undefined) return "";
  const m = Math.floor(seconds / 60);
  const s = seconds % 60;
  return `${m}:${String(s).padStart(2, "0")}`;
}

/** "competition-title-results-2026-09-04.csv" */
export function exportFilename(title: string, suffix: string): string {
  const slug = title.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 60) ||
    "competition";
  return `${slug}-${suffix}-${new Date().toISOString().slice(0, 10)}.csv`;
}
