import { NextRequest, NextResponse } from "next/server";
import { backendUrl, readJson } from "@/lib/backend";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";

async function requireAdmin() {
  const serverClient = await createServerSupabaseClient();
  const { data: { user } } = await serverClient.auth.getUser();
  if (!user) return { error: NextResponse.json({ error: "Unauthorized" }, { status: 401 }) };

  const { data: { session } } = await serverClient.auth.getSession();
  if (!session?.access_token) {
    return { error: NextResponse.json({ error: "Missing active session" }, { status: 401 }) };
  }

  const { data: profile } = await createAdminClient()
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();
  if (profile?.role !== "admin") {
    return { error: NextResponse.json({ error: "Admin access required" }, { status: 403 }) };
  }
  return { accessToken: session.access_token };
}

export async function POST(request: NextRequest) {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const body = await request.json().catch(() => ({}));
  const brief = typeof body.brief === "string" ? body.brief.trim() : "";
  const audience = typeof body.audience === "string" ? body.audience.trim() : "";
  if (brief.length < 12 || brief.length > 4000 || audience.length > 1000) {
    return NextResponse.json({ error: "Describe the campaign in 12–4,000 characters." }, { status: 400 });
  }

  try {
    const response = await fetch(`${backendUrl()}/api/v1/admin/email-campaign-draft`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${auth.accessToken}`,
      },
      body: JSON.stringify({ brief, audience }),
      cache: "no-store",
    });
    const payload = await readJson(response);
    if (response.status === 404) {
      return NextResponse.json(
        { error: "The AI writer is not deployed to the backend yet. Redeploy the Railway backend, then try again." },
        { status: 503 }
      );
    }
    return NextResponse.json(
      response.ok ? payload : { error: payload.detail ?? "Could not create an email draft." },
      { status: response.status }
    );
  } catch {
    return NextResponse.json({ error: "The AI writer is unavailable. Please try again." }, { status: 502 });
  }
}
