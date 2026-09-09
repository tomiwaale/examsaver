import Link from "next/link";
import { redirect } from "next/navigation";
import {
  Activity, ArrowRight, BarChart3, CalendarClock, CheckCircle2, ListChecks,
  Plus, Radio, Trophy, Users,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { assertOrgRole } from "@/lib/org-auth";
import { createAdminClient } from "@/lib/supabase/server";
import type {
  Organization, OrgCompetitionCard, OrgCompetitionOverview,
} from "@/types/database";

export const dynamic = "force-dynamic";

function when(iso: string | null) {
  if (!iso) return "no date set";
  return new Date(iso).toLocaleString("en-GB", {
    day: "numeric", month: "short", hour: "2-digit", minute: "2-digit",
  });
}

/** "in 3 hours" / "in 2 days" — how an admin actually thinks about what's next. */
function countdown(iso: string | null): string {
  if (!iso) return "not scheduled";
  const ms = new Date(iso).getTime() - Date.now();
  if (ms <= 0) return "starting now";
  const minutes = Math.round(ms / 60000);
  if (minutes < 60) return `in ${minutes} min`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return `in ${hours} hour${hours === 1 ? "" : "s"}`;
  const days = Math.round(hours / 24);
  return `in ${days} day${days === 1 ? "" : "s"}`;
}

export default async function OrgOverviewPage({
  params,
}: {
  params: Promise<{ orgId: string }>;
}) {
  const { orgId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) redirect("/no-access");

  const supabase = createAdminClient();

  const [{ data: orgRow }, { data: memberRows }, { data: rollup }] = await Promise.all([
    supabase.from("organizations").select("*").eq("id", orgId).single(),
    supabase.from("organization_members").select("id").eq("org_id", orgId),
    supabase.rpc("get_org_competition_overview", { _org_id: orgId }),
  ]);

  const organization = orgRow as Organization;
  const memberCount = (memberRows ?? []).length;
  const stats = (rollup ?? {}) as Partial<OrgCompetitionOverview>;

  const live = (stats.live ?? []) as OrgCompetitionCard[];
  const upcoming = (stats.upcoming ?? []) as OrgCompetitionCard[];
  const recent = (stats.recent ?? []) as OrgCompetitionCard[];
  const totalCompetitions = stats.total_competitions ?? 0;

  const base = `/dashboard/org/${orgId}`;

  return (
    <div className="space-y-6">
      {/* Header */}
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold text-gray-900">{organization.name}</h1>
          <p className="text-sm text-gray-500 mt-1">
            {totalCompetitions === 0
              ? "Create your first competition to start hosting quiz events."
              : `${totalCompetitions} competition${totalCompetitions === 1 ? "" : "s"} · ${stats.unique_participants ?? 0} student${(stats.unique_participants ?? 0) === 1 ? "" : "s"} reached`}
          </p>
        </div>
        <Link
          href={`${base}/competitions/new`}
          className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
        >
          <Plus className="w-4 h-4" />
          New Competition
        </Link>
      </div>

      {/* Live now — first, because it's the only thing that's time-critical */}
      {live.length > 0 && (
        <div className="space-y-3">
          {live.map((comp) => (
            <Link
              key={comp.id}
              href={`${base}/competitions/${comp.id}/live`}
              className="card p-5 flex flex-wrap items-center gap-4 border-l-4 border-l-success hover:shadow-md transition-shadow"
            >
              <span className="relative flex h-3 w-3 flex-shrink-0">
                <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-success opacity-75" />
                <span className="relative inline-flex rounded-full h-3 w-3 bg-success" />
              </span>
              <div className="flex-1 min-w-0">
                <p className="font-semibold text-gray-900 truncate">{comp.title}</p>
                <p className="text-xs text-gray-500 mt-0.5">
                  Live now · {comp.participants ?? 0} joined · {comp.submissions ?? 0} submitted
                  {comp.ends_at ? ` · ends ${when(comp.ends_at)}` : " · no end time set"}
                </p>
              </div>
              <span className="inline-flex items-center gap-1.5 text-sm font-medium text-primary flex-shrink-0">
                <Radio className="w-4 h-4" /> Watch live <ArrowRight className="w-4 h-4" />
              </span>
            </Link>
          ))}
        </div>
      )}

      {/* Numbers */}
      <div className="grid grid-cols-2 lg:grid-cols-3 xl:grid-cols-6 gap-3">
        <StatTile label="Competitions" value={totalCompetitions}
          hint={`${stats.draft_count ?? 0} draft · ${stats.published_count ?? 0} scheduled`}
          icon={Trophy} tone="purple" />
        <StatTile label="Live now" value={stats.live_count ?? 0}
          hint={(stats.live_count ?? 0) > 0 ? "running right now" : "nothing running"}
          icon={Radio} tone={(stats.live_count ?? 0) > 0 ? "success" : "default"} />
        <StatTile label="Students reached" value={stats.unique_participants ?? 0}
          hint={`${stats.total_participants ?? 0} total entries`} icon={Users} tone="info" />
        <StatTile label="Submissions" value={stats.total_submissions ?? 0}
          hint={stats.completion_rate === null || stats.completion_rate === undefined
            ? "no entries yet"
            : `${stats.completion_rate}% completion`}
          icon={CheckCircle2} tone="success" />
        <StatTile label="Questions" value={stats.question_count ?? 0}
          hint="across all competitions" icon={ListChecks} tone="warning" />
        <StatTile label="Team" value={memberCount} hint="with dashboard access" icon={Users} tone="default" />
      </div>

      {totalCompetitions === 0 ? (
        <div className="card p-8 flex flex-col items-center justify-center text-center border-2 border-dashed border-gray-200">
          <div className="w-14 h-14 bg-primary/10 rounded-2xl flex items-center justify-center mb-4">
            <Trophy className="w-7 h-7 text-primary" />
          </div>
          <h2 className="text-lg font-bold text-gray-900 mb-2">Run your first competition</h2>
          <p className="text-sm text-gray-500 max-w-md">
            Build a question bank by hand or generate it from a document, upload your class
            list, and schedule it. It goes live on its own at the start time, students are
            notified, and the results land here.
          </p>
          <Link
            href={`${base}/competitions/new`}
            className="mt-5 inline-flex items-center gap-2 bg-primary text-white px-4 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
          >
            <Plus className="w-4 h-4" /> New Competition
          </Link>
        </div>
      ) : (
        <div className="grid grid-cols-1 lg:grid-cols-2 gap-5">
          {/* Coming up */}
          <div className="card p-0 overflow-hidden">
            <div className="px-5 py-4 border-b border-gray-100 flex items-center gap-2">
              <CalendarClock className="w-4 h-4 text-primary" />
              <h2 className="text-sm font-bold text-gray-900">Coming up</h2>
            </div>
            {upcoming.length === 0 ? (
              <EmptyState icon={CalendarClock} title="Nothing scheduled"
                description="Published competitions with a start time appear here and go live automatically." />
            ) : (
              <div className="divide-y divide-gray-50">
                {upcoming.map((comp) => (
                  <Link key={comp.id} href={`${base}/competitions/${comp.id}`}
                    className="flex items-center gap-3 px-5 py-3.5 hover:bg-gray-50 transition-colors">
                    <div className="min-w-0 flex-1">
                      <p className="text-sm font-medium text-gray-900 truncate">{comp.title}</p>
                      <p className="text-xs text-gray-400 mt-0.5">
                        {when(comp.starts_at)} · {comp.participants ?? 0} joined
                        {(comp.roster ?? 0) > 0 ? ` of ${comp.roster} invited` : ""}
                      </p>
                    </div>
                    <Badge variant="info">{countdown(comp.starts_at)}</Badge>
                  </Link>
                ))}
              </div>
            )}
          </div>

          {/* Recent results */}
          <div className="card p-0 overflow-hidden">
            <div className="px-5 py-4 border-b border-gray-100 flex items-center gap-2">
              <BarChart3 className="w-4 h-4 text-primary" />
              <h2 className="text-sm font-bold text-gray-900">Recent results</h2>
              <Link href={`${base}/results`}
                className="text-xs font-medium text-primary hover:underline ml-auto">
                See all
              </Link>
            </div>
            {recent.length === 0 ? (
              <EmptyState icon={Activity} title="No finished competitions yet"
                description="Once a competition ends, its results and per-question breakdown land here." />
            ) : (
              <div className="divide-y divide-gray-50">
                {recent.map((comp) => (
                  <Link key={comp.id} href={`${base}/competitions/${comp.id}/results`}
                    className="flex items-center gap-3 px-5 py-3.5 hover:bg-gray-50 transition-colors">
                    <div className="min-w-0 flex-1">
                      <p className="text-sm font-medium text-gray-900 truncate">{comp.title}</p>
                      <p className="text-xs text-gray-400 mt-0.5">
                        {comp.submissions ?? 0} of {comp.participants ?? 0} submitted
                        {comp.ends_at ? ` · ended ${when(comp.ends_at)}` : ""}
                      </p>
                    </div>
                    <div className="text-right flex-shrink-0">
                      <p className="text-sm font-bold text-gray-900">
                        {comp.average_percent === null || comp.average_percent === undefined
                          ? "—"
                          : `${comp.average_percent}%`}
                      </p>
                      <p className="text-xs text-gray-400">average</p>
                    </div>
                  </Link>
                ))}
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
