import { NextRequest, NextResponse } from "next/server";
import { assertOrgEditor, getAccessToken } from "@/lib/org-auth";
import { backendUrl, readJson } from "@/lib/backend";

// GET /api/org/[orgId]/competitions/[compId]/questions/generate/status?materialId=...
export async function GET(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const accessToken = await getAccessToken();
  if (!accessToken) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const base = backendUrl();

  const materialId = req.nextUrl.searchParams.get("materialId");
  if (!materialId) return NextResponse.json({ error: "materialId is required" }, { status: 400 });

  const res = await fetch(`${base}/api/v1/org/${orgId}/documents/${materialId}`, {
    headers: { Authorization: `Bearer ${accessToken}` },
  });

  const data = await readJson(res);
  if (!res.ok) return NextResponse.json({ error: data.detail || "Failed to check status" }, { status: res.status });
  return NextResponse.json(data);
}
