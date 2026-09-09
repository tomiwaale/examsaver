import Link from "next/link";
import { redirect } from "next/navigation";
import { BarChart3, CheckCircle2, Radio, Trophy, Users } from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { assertOrgRole } from "@/lib/org-auth";
import { createAdminClient } from "@/lib/supabase/server";
import { STATUS_META } from "../competitions/[compId]/CompetitionNav";
import type { Competition, OrgCompetitionOverview } from "@/types/database";

export const dynamic = "force-dynamic";

interface Row {
  competition: Competition & { question_count: number };
  joined: number;
  submitted: number;
  averagePercent: number | null;
}

/**
 * Every competition that has results, in one place.
 *
 * The per-competition overview RPC is called once per competition rather than
 * joined in SQL — an org has tens of competitions, not thousands, and reusing
 * the same function the detail page uses means the numbers here can never
 * disagree with the numbers there.
 */
export default async function OrgResultsPage({
  params,
}: {
  params: Promise<{ orgId: string }>;
}) {
  const { orgId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) redirect("/no-access");

  const supabase = createAdminClient();

  const [{ data: comps }, { data: rollup }] = await Promise.all([
    supabase
      .from("competition_summary")
      .select("*")
      .eq("org_id", orgId)
      .in("status", ["live", "ended", "published"])
      .order("created_at", { ascending: false }),
    supabase.rpc("get_org_competition_overview", { _org_id: orgId }),
  ]);

  const competitions = (comps ?? []) as (Competition & { question_count: number })[];
  const stats = (rollup ?? {}) as Partial<OrgCompetitionOverview>;

  const rows: Row[] = await Promise.all(
    competitions.map(async (competition) => {
      const { data } = await supabase.rpc("get_competition_overview", {
        _comp_id: competition.id,
      });
      const overview = (data as { joined_count: number; submitted_count: number; average_percent: number | null }[] | null)?.[0];
      return {
        competition,
        joined: overview?.joined_count ?? 0,
        submitted: overview?.submitted_count ?? 0,
        averagePercent: overview?.average_percent ?? null,
      };
    }),
  );

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-bold text-gray-900">Results</h1>
        <p className="text-sm text-gray-500 mt-1">
          Every competition that has run, with its scores and question breakdown
        </p>
      </div>

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
        <StatTile label="Competitions run" value={(stats.ended_count ?? 0) + (stats.live_count ?? 0)}
          hint={`${stats.ended_count ?? 0} finished · ${stats.live_count ?? 0} live`}
          icon={Trophy} tone="purple" />
        <StatTile label="Students reached" value={stats.unique_participants ?? 0}
          hint={`${stats.total_participants ?? 0} total entries`} icon={Users} tone="info" />
        <StatTile label="Submissions" value={stats.total_submissions ?? 0}
          hint={stats.completion_rate === null || stats.completion_rate === undefined
            ? "no entries yet" : `${stats.completion_rate}% completion`}
          icon={CheckCircle2} tone="success" />
        <StatTile label="Questions asked" value={stats.question_count ?? 0}
          hint="across all competitions" icon={BarChart3} tone="warning" />
      </div>

      <div className="card p-0 overflow-hidden">
        {rows.length === 0 ? (
          <EmptyState
            icon={BarChart3}
            title="No results yet"
            description="Publish and run a competition — its results, per-question breakdown and exports appear here."
          />
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-gray-100 bg-gray-50">
                  <th className="text-left px-5 py-3 font-semibold text-gray-600">Competition</th>
                  <th className="text-left px-5 py-3 font-semibold text-gray-600">Status</th>
                  <th className="text-right px-5 py-3 font-semibold text-gray-600">Participants</th>
                  <th className="text-right px-5 py-3 font-semibold text-gray-600">Submitted</th>
                  <th className="text-right px-5 py-3 font-semibold text-gray-600">Average</th>
                  <th className="w-40" />
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-50">
                {rows.map(({ competition, joined, submitted, averagePercent }) => {
                  const meta = STATUS_META[competition.status];
                  const base = `/dashboard/org/${orgId}/competitions/${competition.id}`;

                  return (
                    <tr key={competition.id} className="hover:bg-gray-50">
                      <td className="px-5 py-4">
                        <p className="font-medium text-gray-900">{competition.title}</p>
                        <p className="text-xs text-gray-400 mt-0.5">
                          {competition.question_count} questions
                          {competition.ends_at
                            ? ` · ended ${new Date(competition.ends_at).toLocaleDateString("en-GB", {
                                day: "numeric", month: "short", year: "numeric",
                              })}`
                            : ""}
                        </p>
                      </td>
                      <td className="px-5 py-4"><Badge variant={meta.variant}>{meta.label}</Badge></td>
                      <td className="px-5 py-4 text-right text-gray-700">{joined}</td>
                      <td className="px-5 py-4 text-right text-gray-700">{submitted}</td>
                      <td className="px-5 py-4 text-right font-semibold text-gray-900">
                        {averagePercent === null ? "—" : `${averagePercent}%`}
                      </td>
                      <td className="px-5 py-4 text-right whitespace-nowrap">
                        {competition.status === "live" && (
                          <Link href={`${base}/live`}
                            className="inline-flex items-center gap-1 text-success text-sm font-medium hover:underline mr-3">
                            <Radio className="w-3.5 h-3.5" /> Live
                          </Link>
                        )}
                        <Link href={`${base}/results`}
                          className="text-primary text-sm font-medium hover:underline">
                          Results
                        </Link>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
}
