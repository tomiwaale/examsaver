import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";

type AdminOk = { adminClient: ReturnType<typeof createAdminClient>; userId: string; accessToken: string };
type AdminErr = { error: NextResponse };

async function requireAdmin(): Promise<AdminOk | AdminErr> {
  const serverClient = await createServerSupabaseClient();
  const {
    data: { user },
  } = await serverClient.auth.getUser();

  if (!user) {
    return { error: NextResponse.json({ error: "Unauthorized" }, { status: 401 }) };
  }

  const {
    data: { session },
  } = await serverClient.auth.getSession();

  if (!session?.access_token) {
    return { error: NextResponse.json({ error: "Missing active session" }, { status: 401 }) };
  }

  const adminClient = createAdminClient();
  const { data: callerProfile } = await adminClient
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();

  if (callerProfile?.role !== "admin") {
    return { error: NextResponse.json({ error: "Admin access required" }, { status: 403 }) };
  }

  return { adminClient, userId: user.id, accessToken: session.access_token };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

export async function POST(req: NextRequest) {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const body = await req.json().catch(() => ({}));

  const subject = typeof body.subject === "string" ? body.subject.trim() : "";
  const htmlBody = typeof body.html_body === "string" ? body.html_body.trim() : "";

  if (!subject || !htmlBody) {
    return NextResponse.json({ error: "`subject` and `html_body` are required" }, { status: 400 });
  }

  const segmentFilter = isRecord(body.segment_filter) ? body.segment_filter : {};
  const parsedLimit = Number(body.limit ?? 1000);
  const limit = Number.isFinite(parsedLimit) ? Math.min(5000, Math.max(1, Math.trunc(parsedLimit))) : 1000;

  const edgeFunctionUrl = `${process.env.NEXT_PUBLIC_SUPABASE_URL}/functions/v1/admin-email-campaign`;

  const response = await fetch(edgeFunctionUrl, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${auth.accessToken}`,
      apikey: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    },
    body: JSON.stringify({
      subject,
      html_body: htmlBody,
      segment_filter: segmentFilter,
      limit,
      dry_run: Boolean(body.dry_run),
    }),
    cache: "no-store",
  });

  const payload = await response.json().catch(() => ({ error: "Invalid response from email service" }));

  return NextResponse.json(payload, { status: response.status });
}
