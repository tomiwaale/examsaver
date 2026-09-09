import { NextRequest, NextResponse } from "next/server";
import { assertOrgRole } from "@/lib/org-auth";
import {
  exportFilename,
  loadCompetitionAnalytics,
  questionStatsToCsv,
  resultsToCsv,
} from "@/lib/competition-analytics";

export const dynamic = "force-dynamic";

// GET /api/org/[orgId]/competitions/[compId]/results/export?type=participants|questions
export async function GET(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> },
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const type = req.nextUrl.searchParams.get("type") === "questions" ? "questions" : "participants";

  try {
    const analytics = await loadCompetitionAnalytics(orgId, compId);
    if (!analytics) return NextResponse.json({ error: "Not found" }, { status: 404 });

    const csv = type === "questions"
      ? questionStatsToCsv(analytics.questions)
      : resultsToCsv(analytics.competition, analytics.results);

    return new NextResponse(csv, {
      headers: {
        "Content-Type": "text/csv; charset=utf-8",
        "Content-Disposition":
          `attachment; filename="${exportFilename(analytics.competition.title, type)}"`,
        "Cache-Control": "no-store",
      },
    });
  } catch (error) {
    return NextResponse.json(
      { error: error instanceof Error ? error.message : "Could not build the export" },
      { status: 500 },
    );
  }
}
