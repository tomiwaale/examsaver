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

/**
 * Void a referral: mark it abusive and claw the granted days back off the
 * referrer's bonus clock.
 *
 * The reversal itself lives in void_referral() (migration 091) rather than
 * here — it has to update the referral, decrement bonus_pro_until and write the
 * negative ledger row together, and a route that did those as three separate
 * PostgREST calls could leave a user paid for a referral we just voided.
 */
export async function POST(req: NextRequest) {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const body = (await req.json()) as Record<string, unknown>;
  const id = body.id;
  const reason = typeof body.reason === "string" ? body.reason.trim() : "";

  if (typeof id !== "string" || id.length === 0) {
    return NextResponse.json({ error: "Missing referral id" }, { status: 400 });
  }

  const { error } = await auth.adminClient.rpc("void_referral", {
    p_id: id,
    p_reason: reason || "Voided by admin",
  });

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 400 });
  }

  return NextResponse.json({ ok: true });
}
