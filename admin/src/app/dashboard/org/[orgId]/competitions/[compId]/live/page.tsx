import { notFound, redirect } from "next/navigation";
import { assertOrgRole } from "@/lib/org-auth";
import { loadCompetitionAnalytics } from "@/lib/competition-analytics";
import CompetitionNav from "../CompetitionNav";
import LiveMonitorClient from "./LiveMonitorClient";

export const dynamic = "force-dynamic";

export default async function CompetitionLivePage({
  params,
}: {
  params: Promise<{ orgId: string; compId: string }>;
}) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) redirect("/no-access");

  const analytics = await loadCompetitionAnalytics(orgId, compId);
  if (!analytics) notFound();

  return (
    <div className="space-y-6">
      <CompetitionNav
        orgId={orgId}
        compId={compId}
        title={analytics.competition.title}
        status={analytics.competition.status}
        subtitle="Watch the room in real time — who has joined, who is answering, who is nearly out of time"
      />
      <LiveMonitorClient orgId={orgId} initialAnalytics={analytics} />
    </div>
  );
}
