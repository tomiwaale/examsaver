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

// POST /api/org/[orgId]/competitions/[compId]/publish
export async function POST(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "editor")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const supabase = createAdminClient();

  // Fetch competition + question count
  const { data: comp } = await supabase
    .from("competition_summary")
    .select("*")
    .eq("id", compId)
    .eq("org_id", orgId)
    .single();

  if (!comp) return NextResponse.json({ error: "Not found" }, { status: 404 });

  if ((comp as { status: string }).status !== "draft") {
    return NextResponse.json(
      { error: "Only draft competitions can be published" },
      { status: 409 }
    );
  }

  const questionCount = (comp as { question_count: number }).question_count ?? 0;
  if (questionCount < 1) {
    return NextResponse.json(
      { error: "Add at least one question before publishing" },
      { status: 422 }
    );
  }

  const { data, error } = await supabase
    .from("competitions")
    .update({ status: "published", published_at: new Date().toISOString() })
    .eq("id", compId)
    .select()
    .single();

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data);
}

// POST to unpublish (back to draft)
export async function DELETE(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "editor")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const supabase = createAdminClient();
  const { data: comp } = await supabase
    .from("competitions").select("status, org_id").eq("id", compId).single();
  if (!comp || comp.org_id !== orgId) return NextResponse.json({ error: "Not found" }, { status: 404 });
  if (!["published"].includes((comp as { status: string }).status)) {
    return NextResponse.json({ error: "Only published competitions can be unpublished" }, { status: 409 });
  }

  const { data, error } = await supabase
    .from("competitions")
    .update({ status: "draft", published_at: null })
    .eq("id", compId)
    .select()
    .single();

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data);
}
