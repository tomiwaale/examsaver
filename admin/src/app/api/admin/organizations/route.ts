import { NextRequest, NextResponse } from "next/server";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";

async function assertPlatformAdmin() {
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return null;

  const { data: profile } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();

  if ((profile as { role: string } | null)?.role !== "admin") return null;
  return user;
}

// GET /api/admin/organizations — list all orgs
export async function GET() {
  const user = await assertPlatformAdmin();
  if (!user) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("organizations")
    .select("*")
    .order("created_at", { ascending: false });

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data);
}

// POST /api/admin/organizations — create org + invite owner
export async function POST(req: NextRequest) {
  const adminUser = await assertPlatformAdmin();
  if (!adminUser) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const body = await req.json();
  const { name, slug, type, affiliated_institution, contact_email, logo_url, owner_email } = body;

  if (!name || !slug || !type || !contact_email || !owner_email) {
    return NextResponse.json({ error: "Missing required fields" }, { status: 400 });
  }

  const supabase = createAdminClient();

  // Create org
  const { data: org, error: orgError } = await supabase
    .from("organizations")
    .insert({
      name,
      slug,
      type,
      affiliated_institution: affiliated_institution ?? null,
      contact_email,
      logo_url: logo_url ?? null,
      created_by: adminUser.id,
    })
    .select()
    .single();

  if (orgError) {
    if (orgError.code === "23505") {
      return NextResponse.json({ error: "A organization with this slug already exists" }, { status: 409 });
    }
    return NextResponse.json({ error: orgError.message }, { status: 500 });
  }

  // Look up whether owner already has an account
  const { data: { users: existingUsers } } = await supabase.auth.admin.listUsers();
  const existingOwner = existingUsers.find((u) => u.email === owner_email);

  if (existingOwner) {
    // User exists — link immediately (accepted)
    const { error: memberError } = await supabase.from("organization_members").insert({
      org_id: org.id,
      user_id: existingOwner.id,
      role: "owner",
      invited_by: adminUser.id,
      accepted_at: new Date().toISOString(),
    });

    if (memberError) {
      return NextResponse.json({ error: memberError.message }, { status: 500 });
    }
  } else {
    // Invite new user via Supabase magic link
    const { data: inviteData, error: inviteError } = await supabase.auth.admin.inviteUserByEmail(owner_email, {
      redirectTo: `${process.env.NEXT_PUBLIC_SITE_URL ?? "https://admin.examsaver.app"}/dashboard/org/${org.id}`,
      data: {
        invited_org_id: org.id,
        invited_role: "owner",
      },
    });

    if (inviteError) {
      // Org was created — don't fail the whole request, just warn
      console.error("Invite error:", inviteError);
      return NextResponse.json({ ...org, invite_warning: inviteError.message });
    }

    // Create pending membership (no accepted_at)
    await supabase.from("organization_members").insert({
      org_id: org.id,
      user_id: inviteData.user.id,
      role: "owner",
      invited_by: adminUser.id,
    });
  }

  return NextResponse.json(org, { status: 201 });
}
