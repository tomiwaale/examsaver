import { NextRequest, NextResponse } from "next/server";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";

/** Verify the caller is a member of this org with at least the given role. */
async function assertOrgRole(
  orgId: string,
  minRole: "viewer" | "editor" | "owner"
): Promise<string | null> {
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return null;

  // Platform admins always pass
  const { data: profile } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();
  if ((profile as { role: string } | null)?.role === "admin") return user.id;

  const adminClient = createAdminClient();
  const ROLE_ORDER = { viewer: 0, editor: 1, owner: 2 };

  const { data: membership } = await adminClient
    .from("organization_members")
    .select("role")
    .eq("org_id", orgId)
    .eq("user_id", user.id)
    .not("accepted_at", "is", null)
    .single();

  if (!membership) return null;
  const memberLevel = ROLE_ORDER[(membership as { role: "viewer" | "editor" | "owner" }).role] ?? -1;
  if (memberLevel < ROLE_ORDER[minRole]) return null;

  return user.id;
}

// GET /api/org/[orgId]/competitions — list org's competitions
export async function GET(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string }> }
) {
  const { orgId } = await params;
  const userId = await assertOrgRole(orgId, "viewer");
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("competition_summary")
    .select("*")
    .eq("org_id", orgId)
    .order("created_at", { ascending: false });

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data);
}

// POST /api/org/[orgId]/competitions — create competition
export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string }> }
) {
  const { orgId } = await params;
  const userId = await assertOrgRole(orgId, "editor");
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const body = await req.json();
  const { title, description, banner_url, starts_at, ends_at, duration_seconds,
          seconds_per_question, visibility, eligibility_email_domain, max_participants,
          randomize_questions, randomize_options, show_explanations } = body;

  if (!title?.trim()) {
    return NextResponse.json({ error: "Please enter a title for the competition." }, { status: 400 });
  }

  // Validate dates before hitting the DB
  const startsAt = starts_at ? new Date(starts_at).toISOString() : null;
  const endsAt   = ends_at   ? new Date(ends_at).toISOString()   : null;

  if (startsAt && endsAt && new Date(endsAt) <= new Date(startsAt)) {
    return NextResponse.json(
      { error: "End date must be after the start date." },
      { status: 400 }
    );
  }

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("competitions")
    .insert({
      org_id: orgId,
      title: title.trim(),
      description: description ?? null,
      banner_url: banner_url ?? null,
      starts_at: startsAt,
      ends_at: endsAt,
      duration_seconds: duration_seconds ?? 1800,
      // When set, the database derives duration_seconds from this and the
      // question count, so whatever is sent above is overwritten on save.
      seconds_per_question: seconds_per_question ?? null,
      visibility: visibility ?? "invite_only",
      eligibility_email_domain: eligibility_email_domain ?? null,
      max_participants: max_participants ?? null,
      randomize_questions: randomize_questions ?? true,
      randomize_options: randomize_options ?? true,
      show_explanations: show_explanations ?? true,
      created_by: userId,
      status: "draft",
    })
    .select()
    .single();

  if (error) {
    // Map known constraint names to human-readable messages
    const msg = error.message.includes("ends_after_starts")
      ? "End date must be after the start date."
      : error.message.includes("seconds_per_question")
      ? "Time per question must be between 5 and 600 seconds."
      : error.message.includes("duration_seconds")
      ? "Total quiz time must be between 30 seconds and 4 hours."
      : "Something went wrong. Please try again.";
    return NextResponse.json({ error: msg }, { status: 500 });
  }
  return NextResponse.json(data, { status: 201 });
}
