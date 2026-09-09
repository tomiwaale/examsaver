import { notFound, redirect } from "next/navigation";
import { assertOrgRole } from "@/lib/org-auth";
import { loadCompetitionAnalytics } from "@/lib/competition-analytics";
import CompetitionNav from "../CompetitionNav";
import ResultsClient from "./ResultsClient";

// Scores change as students submit; a cached page would show stale standings.
export const dynamic = "force-dynamic";

export default async function CompetitionResultsPage({
  params,
}: {
  params: Promise<{ orgId: string; compId: string }>;
}) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) redirect("/no-access");

  const analytics = await loadCompetitionAnalytics(orgId, compId);
  if (!analytics) notFound();

  const { competition, overview } = analytics;

  return (
    <div className="space-y-6">
      <CompetitionNav
        orgId={orgId}
        compId={compId}
        title={competition.title}
        status={competition.status}
        subtitle={`${overview.question_count} questions · ${overview.submitted_count} of ${overview.joined_count} participants submitted`}
      />
      <ResultsClient orgId={orgId} analytics={analytics} />
    </div>
  );
}
