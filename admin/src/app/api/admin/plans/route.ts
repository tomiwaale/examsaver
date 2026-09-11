import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";

const PRICE_FIELDS = [
  "weekly_price_ngn",
  "weekly_price_usd",
  "monthly_price_ngn",
  "monthly_price_usd",
  "yearly_price_ngn",
  "yearly_price_usd",
] as const;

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

export async function GET() {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const { data, error } = await auth.adminClient
    .from("subscription_plans")
    .select(
      "id, display_name, weekly_price_ngn, weekly_price_usd, " +
        "monthly_price_ngn, monthly_price_usd, yearly_price_ngn, yearly_price_usd"
    )
    .in("id", ["standard", "premium"])
    .order("sort_order", { ascending: true });

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }
  return NextResponse.json({ plans: data ?? [] });
}

export async function PATCH(req: NextRequest) {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const body = (await req.json()) as Record<string, unknown>;
  const id = body.id;

  if (id !== "standard" && id !== "premium") {
    return NextResponse.json({ error: "Invalid plan id" }, { status: 400 });
  }

  const update: Record<string, number> = {};
  for (const field of PRICE_FIELDS) {
    const raw = body[field];
    if (raw === undefined || raw === null || raw === "") continue;
    const n = Number(raw);
    if (!Number.isFinite(n) || n < 0) {
      return NextResponse.json({ error: `Invalid value for ${field}` }, { status: 400 });
    }
    update[field] = n;
  }

  if (Object.keys(update).length === 0) {
    return NextResponse.json({ error: "No valid price fields provided" }, { status: 400 });
  }

  const { data, error } = await auth.adminClient
    .from("subscription_plans")
    .update(update)
    .eq("id", id)
    .select(
      "id, display_name, monthly_price_ngn, monthly_price_usd, yearly_price_ngn, yearly_price_usd"
    )
    .single();

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }
  return NextResponse.json({ success: true, plan: data });
}
