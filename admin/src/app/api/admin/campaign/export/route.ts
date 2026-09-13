import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";
import { csvCell } from "@/lib/competition-analytics";
import type { CampaignEligibleUser, CampaignTarget } from "@/types/database";

export const dynamic = "force-dynamic";

const ELIGIBLE_TYPES = ["eligible", "excluded"] as const;
const TARGET_TYPES = ["upgrade", "almost", "reengage"] as const;

type ExportType = (typeof ELIGIBLE_TYPES)[number] | (typeof TARGET_TYPES)[number];

function isExportType(v: string): v is ExportType {
  return (ELIGIBLE_TYPES as readonly string[]).includes(v) ||
    (TARGET_TYPES as readonly string[]).includes(v);
}

/** Excel only reads a UTF-8 CSV as UTF-8 when it starts with a BOM. */
function toCsv(header: string[], body: unknown[][]): string {
  return (
    "﻿" +
    [header.map(csvCell).join(","), ...body.map((r) => r.map(csvCell).join(","))].join("\r\n") +
    "\r\n"
  );
}

export async function GET(req: NextRequest) {
  const serverClient = await createServerSupabaseClient();
  const {
    data: { user },
  } = await serverClient.auth.getUser();

  if (!user) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const adminClient = createAdminClient();
  const { data: callerProfile } = await adminClient
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();

  if (callerProfile?.role !== "admin") {
    return NextResponse.json({ error: "Admin access required" }, { status: 403 });
  }

  const params = req.nextUrl.searchParams;
  const rawType = params.get("type") ?? "eligible";
  if (!isExportType(rawType)) {
    return NextResponse.json({ error: `Unknown export type: ${rawType}` }, { status: 400 });
  }

  const parsedStreak = Number(params.get("streak"));
  const minStreak = Number.isFinite(parsedStreak)
    ? Math.min(30, Math.max(1, Math.trunc(parsedStreak)))
    : 7;

  // The filename carries the date because eligibility is a moving target — a
  // streak dies overnight and a period lapses at its own hour, so an export is
  // only ever the answer for the day it was taken.
  const stamp = new Date().toISOString().slice(0, 10);
  const filename = `campaign-${rawType}-${minStreak}d-${stamp}.csv`;

  let csv: string;

  if (rawType === "eligible" || rawType === "excluded") {
    const { data, error } = await adminClient.rpc("campaign_eligible_users", {
      p_min_streak: minStreak,
      p_sources: rawType === "eligible" ? ["paid"] : ["trial", "comped", "bonus"],
      // Cooldown users are listed with a flag rather than dropped: a payout
      // record that silently omits someone cannot be checked against.
      p_exclude_cooldown: false,
    });
    if (error) {
      return NextResponse.json({ error: error.message }, { status: 500 });
    }

    const rows = (data ?? []) as CampaignEligibleUser[];
    csv = toCsv(
      [
        "Name",
        "Username",
        "Email",
        "Phone",
        "Plan",
        "Plan status",
        "Plan source",
        "Billing cycle",
        "Period ends",
        "Streak",
        "Streak last date",
        "Studied today",
        "Freeze active",
        "Verified study days (7d)",
        "Quizzes (7d)",
        "XP",
        "Joined",
        "In cooldown",
        "Eligible again",
        "User ID",
      ],
      rows.map((u) => [
        u.display_name,
        u.username,
        u.email,
        u.phone,
        u.plan,
        u.plan_status,
        u.plan_source,
        u.billing_cycle,
        u.current_period_end,
        u.streak,
        u.streak_last_date,
        u.studied_today ? "yes" : "no",
        u.freeze_active ? "yes" : "no",
        u.active_days_7d,
        u.quizzes_7d,
        u.xp,
        u.joined_at,
        u.in_cooldown ? "yes" : "no",
        u.cooldown_until,
        u.user_id,
      ])
    );
  } else {
    const { data, error } = await adminClient.rpc("campaign_conversion_targets", {
      p_min_streak: minStreak,
      p_bucket: rawType,
      p_limit: 1000,
    });
    if (error) {
      return NextResponse.json({ error: error.message }, { status: 500 });
    }

    const rows = (data ?? []) as CampaignTarget[];
    csv = toCsv(
      [
        "Name",
        "Username",
        "Email",
        "Phone",
        "Plan",
        "Plan source",
        "Streak",
        "Streak last date",
        "Days to qualify",
        "XP",
        "Joined",
        "User ID",
      ],
      rows.map((u) => [
        u.display_name,
        u.username,
        u.email,
        u.phone,
        u.plan,
        u.plan_source,
        u.streak,
        u.streak_last_date,
        u.days_to_qualify,
        u.xp,
        u.joined_at,
        u.user_id,
      ])
    );
  }

  return new NextResponse(csv, {
    headers: {
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="${filename}"`,
      "Cache-Control": "no-store",
    },
  });
}
