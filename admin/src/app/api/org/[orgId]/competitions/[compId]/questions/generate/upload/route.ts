import { NextRequest, NextResponse } from "next/server";
import { assertOrgEditor, getAccessToken } from "@/lib/org-auth";

// POST /api/org/[orgId]/competitions/[compId]/questions/generate/upload
// Forwards an uploaded document to the backend for text extraction. The
// competition id isn't needed by the backend (documents are org-scoped, not
// competition-scoped, so the same upload could in principle back more than
// one competition) but the route lives under it for consistency with the
// rest of the question-authoring API.
export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const accessToken = await getAccessToken();
  if (!accessToken) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const backendUrl = process.env.BACKEND_URL;
  if (!backendUrl) return NextResponse.json({ error: "Backend is not configured" }, { status: 500 });

  const incoming = await req.formData();
  const file = incoming.get("file");
  if (!(file instanceof File)) return NextResponse.json({ error: "file is required" }, { status: 400 });

  const forward = new FormData();
  forward.set("file", file, file.name);
  forward.set("title", (incoming.get("title") as string) || file.name);

  const res = await fetch(`${backendUrl}/api/v1/org/${orgId}/documents/upload`, {
    method: "POST",
    headers: { Authorization: `Bearer ${accessToken}` },
    body: forward,
  });

  const data = await res.json();
  if (!res.ok) return NextResponse.json({ error: data.detail || "Upload failed" }, { status: res.status });
  return NextResponse.json(data);
}
