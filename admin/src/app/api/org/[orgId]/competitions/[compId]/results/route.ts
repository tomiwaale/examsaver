import { NextRequest, NextResponse } from "next/server";
import { assertOrgRole } from "@/lib/org-auth";
import { loadCompetitionAnalytics } from "@/lib/competition-analytics";

// Always fresh: this is the live monitor's polling fallback as well as the
// results page's data source, and a cached response would show a finished
// competition as still running.
export const dynamic = "force-dynamic";

// GET /api/org/[orgId]/competitions/[compId]/results
export async function GET(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> },
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  try {
    const analytics = await loadCompetitionAnalytics(orgId, compId);
    if (!analytics) return NextResponse.json({ error: "Not found" }, { status: 404 });
    return NextResponse.json(analytics);
  } catch (error) {
    return NextResponse.json(
      { error: error instanceof Error ? error.message : "Could not load results" },
      { status: 500 },
    );
  }
}
