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

// GET /api/org/[orgId]/competitions/[compId]/questions
export async function GET(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("competition_questions")
    .select("*")
    .eq("competition_id", compId)
    .order("display_order", { ascending: true });

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data ?? []);
}

// POST /api/org/[orgId]/competitions/[compId]/questions — add a question
export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const body = await req.json();
  const { question_text, options, correct_option, explanation, topic, difficulty, display_order } = body;

  // Validate
  if (!question_text?.trim()) return NextResponse.json({ error: "question_text is required" }, { status: 400 });
  if (!Array.isArray(options) || options.length !== 4 || options.some((o: unknown) => !o)) {
    return NextResponse.json({ error: "options must be an array of exactly 4 non-empty strings" }, { status: 400 });
  }
  if (typeof correct_option !== "number" || correct_option < 0 || correct_option > 3) {
    return NextResponse.json({ error: "correct_option must be 0–3" }, { status: 400 });
  }

  const supabase = createAdminClient();

  // Guard: comp must exist and belong to this org and not be live/ended
  const { data: comp } = await supabase
    .from("competitions").select("status, org_id").eq("id", compId).single();
  if (!comp || comp.org_id !== orgId) return NextResponse.json({ error: "Not found" }, { status: 404 });
  if (["live", "ended"].includes((comp as { status: string }).status)) {
    return NextResponse.json({ error: "Cannot add questions to a live or ended competition" }, { status: 409 });
  }

  // Auto-compute display_order if not provided
  let order = display_order;
  if (order === undefined || order === null) {
    const { count } = await supabase
      .from("competition_questions")
      .select("id", { count: "exact", head: true })
      .eq("competition_id", compId);
    order = count ?? 0;
  }

  const { data, error } = await supabase
    .from("competition_questions")
    .insert({
      competition_id: compId,
      question_text: question_text.trim(),
      options,
      correct_option,
      explanation: explanation ?? null,
      topic: topic ?? null,
      difficulty: difficulty ?? "medium",
      display_order: order,
    })
    .select()
    .single();

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data, { status: 201 });
}
