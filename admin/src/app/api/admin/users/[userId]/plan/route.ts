import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";

const VALID_PLANS = ["free", "standard", "premium"] as const;
const VALID_CYCLES = ["monthly", "yearly"] as const;

type Plan = (typeof VALID_PLANS)[number];
type Cycle = (typeof VALID_CYCLES)[number];

export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ userId: string }> }
) {
  try {
    const { userId } = await params;

    // Verify the caller is authenticated
    const serverClient = await createServerSupabaseClient();
    const {
      data: { user },
    } = await serverClient.auth.getUser();

    if (!user) {
      return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
    }

    const adminClient = createAdminClient();

    // Check caller has admin role
    const { data: callerProfile } = await adminClient
      .from("profiles")
      .select("role")
      .eq("id", user.id)
      .single();

    if (callerProfile?.role !== "admin") {
      return NextResponse.json({ error: "Admin access required" }, { status: 403 });
    }

    const body = await req.json();
    const { plan, billing_cycle = "monthly", note } = body as {
      plan: Plan;
      billing_cycle?: Cycle;
      note?: string;
    };

    if (!VALID_PLANS.includes(plan)) {
      return NextResponse.json({ error: "Invalid plan" }, { status: 400 });
    }
    if (!VALID_CYCLES.includes(billing_cycle)) {
      return NextResponse.json({ error: "Invalid billing_cycle" }, { status: 400 });
    }

    // Fetch target user's current plan for audit log
    const { data: targetProfile } = await adminClient
      .from("profiles")
      .select("plan")
      .eq("id", userId)
      .single();

    if (!targetProfile) {
      return NextResponse.json({ error: "User not found" }, { status: 404 });
    }

    const oldPlan = (targetProfile.plan as string) ?? "free";
    const now = new Date();

    // Build profile update payload
    let updatePayload: Record<string, unknown>;
    let periodEnd: string | null = null;

    if (plan === "free") {
      updatePayload = {
        plan: "free",
        plan_status: "active",
        current_period_start: null,
        current_period_end: null,
        trial_ends_at: null,
        plan_changed_at: now.toISOString(),
      };
    } else {
      const periodDays = billing_cycle === "yearly" ? 365 : 31;
      const periodEndDate = new Date(now.getTime() + periodDays * 24 * 60 * 60 * 1000);
      periodEnd = periodEndDate.toISOString();

      updatePayload = {
        plan,
        plan_status: "active",
        current_period_start: now.toISOString(),
        current_period_end: periodEnd,
        trial_ends_at: null,
        plan_changed_at: now.toISOString(),
      };
    }

    await adminClient.from("profiles").update(updatePayload).eq("id", userId);

    // Log billing event
    const planOrder: Record<string, number> = { free: 0, standard: 1, premium: 2 };
    const eventType =
      (planOrder[plan] ?? 0) >= (planOrder[oldPlan] ?? 0)
        ? "plan_upgraded"
        : "plan_downgraded";

    await adminClient.from("billing_events").insert({
      user_id: userId,
      event_type: eventType,
      from_plan: oldPlan,
      to_plan: plan,
      metadata: {
        admin_id: user.id,
        billing_cycle,
        admin_override: true,
        note: note ?? null,
      },
    });

    return NextResponse.json({
      success: true,
      user_id: userId,
      plan,
      billing_cycle,
      period_end: periodEnd,
    });
  } catch (err) {
    console.error("Admin plan change error:", err);
    return NextResponse.json({ error: "Internal server error" }, { status: 500 });
  }
}
