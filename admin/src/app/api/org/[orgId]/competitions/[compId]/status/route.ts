import { NextRequest, NextResponse } from "next/server";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";

async function assertOrgRole(orgId: string, minRole: "editor" | "owner") {
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return null;

  const { data: profile } = await supabase
    .from("profiles").select("role").eq("id", user.id).single();
  if ((profile as { role: string } | null)?.role === "admin") return user.id;

  const adminClient = createAdminClient();
  const ROLE_ORDER = { viewer: 0, editor: 1, owner: 2 };
  const { data: m } = await adminClient
    .from("organization_members").select("role")
    .eq("org_id", orgId).eq("user_id", user.id).not("accepted_at", "is", null).single();
  if (!m) return null;
  if ((ROLE_ORDER[(m as { role: "viewer" | "editor" | "owner" }).role] ?? -1) < ROLE_ORDER[minRole]) return null;
  return user.id;
}

// POST /api/org/[orgId]/competitions/[compId]/status
// body: { action: "go_live" | "end" }
export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "editor")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const body = await req.json().catch(() => ({}));
  const action = body.action as string | undefined;

  if (action !== "go_live" && action !== "end") {
    return NextResponse.json(
      { error: "action must be 'go_live' or 'end'" },
      { status: 400 }
    );
  }

  const supabase = createAdminClient();

  const { data: comp } = await supabase
    .from("competitions")
    .select("status, org_id")
    .eq("id", compId)
    .single();

  if (!comp || (comp as { org_id: string }).org_id !== orgId) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }

  const currentStatus = (comp as { status: string }).status;

  if (action === "go_live") {
    if (currentStatus !== "published") {
      return NextResponse.json(
        { error: "Only published competitions can go live" },
        { status: 409 }
      );
    }
    const { data, error } = await supabase
      .from("competitions")
      .update({ status: "live" })
      .eq("id", compId)
      .select()
      .single();
    if (error) return NextResponse.json({ error: error.message }, { status: 500 });
    return NextResponse.json(data);
  }

  // action === "end"
  if (currentStatus !== "live") {
    return NextResponse.json(
      { error: "Only live competitions can be ended" },
      { status: 409 }
    );
  }
  const { data, error } = await supabase
    .from("competitions")
    .update({ status: "ended" })
    .eq("id", compId)
    .select()
    .single();
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data);
}
