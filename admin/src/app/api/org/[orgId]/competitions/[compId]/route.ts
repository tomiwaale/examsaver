import { NextRequest, NextResponse } from "next/server";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";

async function assertOrgRole(orgId: string, minRole: "viewer" | "editor" | "owner") {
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

// GET /api/org/[orgId]/competitions/[compId]
export async function GET(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("competition_summary")
    .select("*")
    .eq("id", compId)
    .eq("org_id", orgId)
    .single();

  if (error || !data) return NextResponse.json({ error: "Not found" }, { status: 404 });
  return NextResponse.json(data);
}

// PATCH /api/org/[orgId]/competitions/[compId]
export async function PATCH(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "editor")) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const body = await req.json();
  const allowed = [
    "title", "description", "banner_url", "starts_at", "ends_at",
    "duration_seconds", "seconds_per_question", "visibility", "eligibility_email_domain",
    "max_participants", "randomize_questions", "randomize_options", "show_explanations",
  ];
  const updates: Record<string, unknown> = {};
  for (const key of allowed) {
    if (key in body) {
      // Normalise date strings to ISO so the DB constraint comparison is reliable
      if ((key === "starts_at" || key === "ends_at") && body[key]) {
        updates[key] = new Date(body[key]).toISOString();
      } else {
        updates[key] = body[key];
      }
    }
  }

  if (Object.keys(updates).length === 0) {
    return NextResponse.json({ error: "No valid fields" }, { status: 400 });
  }

  // Validate date ordering before hitting the DB
  const startsAt = (updates.starts_at ?? null) as string | null;
  const endsAt   = (updates.ends_at   ?? null) as string | null;
  if (startsAt && endsAt && new Date(endsAt) <= new Date(startsAt)) {
    return NextResponse.json({ error: "End date must be after the start date." }, { status: 400 });
  }

  const supabase = createAdminClient();

  // Guard: can't edit live/ended competitions
  const { data: existing } = await supabase
    .from("competitions").select("status, org_id").eq("id", compId).single();
  if (!existing || existing.org_id !== orgId) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }
  if (["live", "ended"].includes((existing as { status: string }).status)) {
    return NextResponse.json({ error: "Cannot edit a live or ended competition" }, { status: 409 });
  }

  const { data, error } = await supabase
    .from("competitions").update(updates).eq("id", compId).select().single();

  if (error) {
    const msg = error.message.includes("ends_after_starts")
      ? "End date must be after the start date."
      : error.message.includes("duration_seconds")
      ? "Duration must be between 5 minutes and 4 hours."
      : "Something went wrong. Please try again.";
    return NextResponse.json({ error: msg }, { status: 500 });
  }
  return NextResponse.json(data);
}

// DELETE /api/org/[orgId]/competitions/[compId]
export async function DELETE(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "owner")) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const supabase = createAdminClient();
  const { data: existing } = await supabase
    .from("competitions").select("status, org_id").eq("id", compId).single();
  if (!existing || existing.org_id !== orgId) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }
  if ((existing as { status: string }).status !== "draft") {
    return NextResponse.json({ error: "Only draft competitions can be deleted" }, { status: 409 });
  }

  const { error } = await supabase.from("competitions").delete().eq("id", compId);
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return new NextResponse(null, { status: 204 });
}
