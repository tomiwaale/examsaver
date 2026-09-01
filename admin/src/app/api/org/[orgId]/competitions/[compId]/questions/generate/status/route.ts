import { NextRequest, NextResponse } from "next/server";
import { assertOrgEditor, getAccessToken } from "@/lib/org-auth";

// GET /api/org/[orgId]/competitions/[compId]/questions/generate/status?materialId=...
export async function GET(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const accessToken = await getAccessToken();
  if (!accessToken) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const backendUrl = process.env.BACKEND_URL;
  if (!backendUrl) return NextResponse.json({ error: "Backend is not configured" }, { status: 500 });

  const materialId = req.nextUrl.searchParams.get("materialId");
  if (!materialId) return NextResponse.json({ error: "materialId is required" }, { status: 400 });

  const res = await fetch(`${backendUrl}/api/v1/org/${orgId}/documents/${materialId}`, {
    headers: { Authorization: `Bearer ${accessToken}` },
  });

  const data = await res.json();
  if (!res.ok) return NextResponse.json({ error: data.detail || "Failed to check status" }, { status: res.status });
  return NextResponse.json(data);
}
