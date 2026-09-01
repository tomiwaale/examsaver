import { NextRequest, NextResponse } from "next/server";
import { createAdminClient } from "@/lib/supabase/server";
import { assertOrgEditor } from "@/lib/org-auth";

// POST /api/org/[orgId]/competitions/[compId]/questions/bulk — insert several
// approved AI-generated drafts at once, same validation as the single-question
// POST in ../questions/route.ts.
export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const body = await req.json();
  const drafts = body.questions;
  if (!Array.isArray(drafts) || drafts.length === 0) {
    return NextResponse.json({ error: "questions must be a non-empty array" }, { status: 400 });
  }

  for (const q of drafts) {
    if (!q.question_text?.trim()) {
      return NextResponse.json({ error: "Every question requires question_text" }, { status: 400 });
    }
    if (!Array.isArray(q.options) || q.options.length !== 4 || q.options.some((o: unknown) => !o)) {
      return NextResponse.json({ error: "Every question needs exactly 4 non-empty options" }, { status: 400 });
    }
    if (typeof q.correct_option !== "number" || q.correct_option < 0 || q.correct_option > 3) {
      return NextResponse.json({ error: "correct_option must be 0–3" }, { status: 400 });
    }
  }

  const supabase = createAdminClient();

  const { data: comp } = await supabase
    .from("competitions").select("status, org_id").eq("id", compId).single();
  if (!comp || comp.org_id !== orgId) return NextResponse.json({ error: "Not found" }, { status: 404 });
  if (["live", "ended"].includes((comp as { status: string }).status)) {
    return NextResponse.json({ error: "Cannot add questions to a live or ended competition" }, { status: 409 });
  }

  const { count: existingCount } = await supabase
    .from("competition_questions")
    .select("id", { count: "exact", head: true })
    .eq("competition_id", compId);
  let order = existingCount ?? 0;

  const rows = drafts.map((q) => ({
    competition_id: compId,
    question_text: q.question_text.trim(),
    options: q.options,
    correct_option: q.correct_option,
    explanation: q.explanation ?? null,
    topic: q.topic ?? null,
    difficulty: q.difficulty ?? "medium",
    display_order: order++,
  }));

  const { data, error } = await supabase
    .from("competition_questions")
    .insert(rows)
    .select();

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data, { status: 201 });
}
