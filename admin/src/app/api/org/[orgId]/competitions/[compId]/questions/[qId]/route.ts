import { NextRequest, NextResponse } from "next/server";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";

async function assertOrgEditor(orgId: string) {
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
  if ((ROLE_ORDER[(m as { role: "viewer" | "editor" | "owner" }).role] ?? -1) < ROLE_ORDER["editor"]) return null;
  return user.id;
}

// PATCH /api/org/[orgId]/competitions/[compId]/questions/[qId]
export async function PATCH(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string; qId: string }> }
) {
  const { orgId, compId, qId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const body = await req.json();
  const allowed = ["question_text", "options", "correct_option", "explanation", "topic", "difficulty", "display_order"];
  const updates: Record<string, unknown> = {};
  for (const key of allowed) {
    if (key in body) updates[key] = body[key];
  }

  if ("options" in updates) {
    const opts = updates.options as unknown[];
    if (!Array.isArray(opts) || opts.length !== 4 || opts.some((o) => !o)) {
      return NextResponse.json({ error: "options must be 4 non-empty strings" }, { status: 400 });
    }
  }
  if ("correct_option" in updates) {
    const co = updates.correct_option as number;
    if (typeof co !== "number" || co < 0 || co > 3) {
      return NextResponse.json({ error: "correct_option must be 0–3" }, { status: 400 });
    }
  }

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("competition_questions")
    .update(updates)
    .eq("id", qId)
    .eq("competition_id", compId)
    .select()
    .single();

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data);
}

// DELETE /api/org/[orgId]/competitions/[compId]/questions/[qId]
export async function DELETE(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string; qId: string }> }
) {
  const { orgId, compId, qId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const supabase = createAdminClient();
  const { error } = await supabase
    .from("competition_questions")
    .delete()
    .eq("id", qId)
    .eq("competition_id", compId);

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return new NextResponse(null, { status: 204 });
}
