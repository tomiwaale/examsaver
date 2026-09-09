import { NextRequest, NextResponse } from "next/server";
import { assertOrgRole } from "@/lib/org-auth";
import { createAdminClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

/**
 * POST — email everyone on the roster who hasn't been invited yet.
 *
 * Dispatch goes through the enqueue_competition_notification RPC rather than a
 * direct call to the edge function: the database already holds the cron secret
 * in Vault (migration 068), so the admin app never needs a copy of it. The
 * edge function decides who is actually uninvited and stamps invited_at only
 * for the sends that succeed, so pressing this twice does not double-mail.
 */
export async function POST(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> },
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "editor")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const supabase = createAdminClient();

  const { data: comp } = await supabase
    .from("competitions")
    .select("id, status")
    .eq("id", compId)
    .eq("org_id", orgId)
    .single();

  if (!comp) return NextResponse.json({ error: "Not found" }, { status: 404 });

  if ((comp as { status: string }).status === "draft") {
    return NextResponse.json(
      { error: "Publish the competition before inviting students — a draft has nothing for them to join." },
      { status: 409 },
    );
  }

  const { count: pending } = await supabase
    .from("competition_roster")
    .select("id", { count: "exact", head: true })
    .eq("competition_id", compId)
    .is("invited_at", null);

  if (!pending) {
    return NextResponse.json(
      { error: "Everyone on this roster has already been invited." },
      { status: 409 },
    );
  }

  const { data, error } = await supabase.rpc("enqueue_competition_notification", {
    _comp_id: compId,
    _kind: "invite",
  });

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });

  return NextResponse.json({ ok: true, queued: pending, notification_id: data ?? null });
}
