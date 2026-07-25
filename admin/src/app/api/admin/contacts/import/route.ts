import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";

type AdminOk = { adminClient: ReturnType<typeof createAdminClient>; userId: string };
type AdminErr = { error: NextResponse };

async function requireAdmin(): Promise<AdminOk | AdminErr> {
  const serverClient = await createServerSupabaseClient();
  const {
    data: { user },
  } = await serverClient.auth.getUser();

  if (!user) {
    return { error: NextResponse.json({ error: "Unauthorized" }, { status: 401 }) };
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

  return { adminClient, userId: user.id };
}

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export async function POST(req: NextRequest) {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const body = await req.json().catch(() => ({}));
  const rawEmails = Array.isArray(body.emails) ? body.emails : [];
  const importBatch = typeof body.import_batch === "string" ? body.import_batch.trim() : "";

  if (!importBatch) {
    return NextResponse.json({ error: "`import_batch` is required" }, { status: 400 });
  }

  const seen = new Set<string>();
  const valid: string[] = [];
  let invalid = 0;

  for (const raw of rawEmails) {
    if (typeof raw !== "string") {
      invalid += 1;
      continue;
    }
    const email = raw.trim().toLowerCase();
    if (!email) continue;
    if (!EMAIL_RE.test(email)) {
      invalid += 1;
      continue;
    }
    if (seen.has(email)) continue;
    seen.add(email);
    valid.push(email);
  }

  if (valid.length === 0) {
    return NextResponse.json({ error: "No valid email addresses provided" }, { status: 400 });
  }

  // Never overwrite an existing app_user row's source, never clobber an
  // existing import's original batch tag.
  const { data: existing, error: existingError } = await auth.adminClient
    .from("marketing_contacts")
    .select("email")
    .in("email", valid);

  if (existingError) {
    return NextResponse.json({ error: existingError.message }, { status: 500 });
  }

  const alreadyExisted = new Set((existing ?? []).map((row: { email: string }) => row.email.toLowerCase()));
  const toInsert = valid.filter((email) => !alreadyExisted.has(email));

  if (toInsert.length > 0) {
    const { error: insertError } = await auth.adminClient
      .from("marketing_contacts")
      .insert(
        toInsert.map((email) => ({
          email,
          source: "import",
          import_batch: importBatch,
        }))
      );

    if (insertError) {
      return NextResponse.json({ error: insertError.message }, { status: 500 });
    }
  }

  return NextResponse.json({
    inserted: toInsert.length,
    already_existed: alreadyExisted.size,
    invalid,
  });
}
