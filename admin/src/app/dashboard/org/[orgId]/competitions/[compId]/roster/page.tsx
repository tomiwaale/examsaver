import { notFound, redirect } from "next/navigation";
import { assertOrgRole } from "@/lib/org-auth";
import { createAdminClient } from "@/lib/supabase/server";
import { loadCompetitionAnalytics } from "@/lib/competition-analytics";
import CompetitionNav from "../CompetitionNav";
import RosterClient from "./RosterClient";
import type { CompetitionRosterEntry } from "@/types/database";

export const dynamic = "force-dynamic";

export default async function CompetitionRosterPage({
  params,
}: {
  params: Promise<{ orgId: string; compId: string }>;
}) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) redirect("/no-access");
  const canEdit = Boolean(await assertOrgRole(orgId, "editor"));

  const analytics = await loadCompetitionAnalytics(orgId, compId);
  if (!analytics) notFound();

  const supabase = createAdminClient();
  const { data: roster } = await supabase
    .from("competition_roster")
    .select("*")
    .eq("competition_id", compId)
    .order("created_at", { ascending: true });

  const { competition } = analytics;

  return (
    <div className="space-y-6">
      <CompetitionNav
        orgId={orgId}
        compId={compId}
        title={competition.title}
        status={competition.status}
        subtitle="Your class list — pre-register students, invite them directly, and see who never showed up"
      />
      <RosterClient
        orgId={orgId}
        compId={compId}
        canEdit={canEdit}
        competitionStatus={competition.status}
        inviteCode={competition.invite_code}
        initialRoster={(roster ?? []) as CompetitionRosterEntry[]}
        results={analytics.results}
      />
    </div>
  );
}
