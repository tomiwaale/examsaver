import { NextRequest, NextResponse } from "next/server";
import { createAdminClient } from "@/lib/supabase/server";

// POST /api/public/register-org
// Open endpoint — creates a Supabase user account (or reuses an existing one),
// then creates an organisation in 'pending' status and links them as owner.
export async function POST(req: NextRequest) {
  const body = await req.json();
  const { account, org } = body as {
    account: { email: string; password: string; displayName: string };
    org: {
      name: string;
      slug: string;
      type: string;
      affiliated_institution: string | null;
      contact_person: string | null;
      contact_email: string;
      description: string | null;
    };
  };

  if (
    !account?.email || !account?.password || !account?.displayName ||
    !org?.name || !org?.slug || !org?.type || !org?.contact_email
  ) {
    return NextResponse.json({ error: "Missing required fields" }, { status: 400 });
  }

  const supabase = createAdminClient();

  // 1. Create (or look up) the user account
  let userId: string;

  const { data: { users: existing } } = await supabase.auth.admin.listUsers();
  const existingUser = existing.find((u) => u.email === account.email);

  if (existingUser) {
    // Account already exists — check if they already own an org
    const { data: existingMembership } = await supabase
      .from("organization_members")
      .select("org_id")
      .eq("user_id", existingUser.id)
      .limit(1)
      .single();

    if (existingMembership) {
      return NextResponse.json(
        { error: "An account with this email is already linked to an organisation. Sign in instead." },
        { status: 409 }
      );
    }

    userId = existingUser.id;
  } else {
    // Create new user
    const { data: newUser, error: createError } = await supabase.auth.admin.createUser({
      email: account.email,
      password: account.password,
      email_confirm: true,
      user_metadata: { display_name: account.displayName },
    });

    if (createError || !newUser.user) {
      return NextResponse.json({ error: createError?.message ?? "Failed to create account" }, { status: 500 });
    }

    userId = newUser.user.id;

    // Update the profile display_name (profiles row is created by a DB trigger on auth.users insert)
    await supabase
      .from("profiles")
      .update({ display_name: account.displayName })
      .eq("id", userId);
  }

  // 2. Create the organisation in 'pending' status
  const { data: newOrg, error: orgError } = await supabase
    .from("organizations")
    .insert({
      name: org.name,
      slug: org.slug,
      type: org.type,
      affiliated_institution: org.affiliated_institution,
      contact_person: org.contact_person,
      contact_email: org.contact_email,
      description: org.description,
      status: "pending",
      created_by: userId,
    })
    .select()
    .single();

  if (orgError) {
    if (orgError.code === "23505") {
      return NextResponse.json(
        { error: "An organisation with this slug already exists. Please choose a different slug." },
        { status: 409 }
      );
    }
    return NextResponse.json({ error: orgError.message }, { status: 500 });
  }

  // 3. Create the owner membership (accepted immediately — they registered themselves)
  const { error: memberError } = await supabase
    .from("organization_members")
    .insert({
      org_id: newOrg.id,
      user_id: userId,
      role: "owner",
      invited_by: userId,
      accepted_at: new Date().toISOString(),
    });

  if (memberError) {
    // Roll back the org to avoid orphaned pending records
    await supabase.from("organizations").delete().eq("id", newOrg.id);
    return NextResponse.json({ error: memberError.message }, { status: 500 });
  }

  return NextResponse.json({ id: newOrg.id }, { status: 201 });
}
