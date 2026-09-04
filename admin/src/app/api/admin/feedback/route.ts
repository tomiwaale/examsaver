import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";
import type { FeedbackStatus } from "@/types/database";

const STATUSES: FeedbackStatus[] = ["new", "in_progress", "resolved", "wont_fix"];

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
 * Triage one piece of feedback: change its status, attach an internal note, or
 * both. handled_by / handled_at are stamped here rather than sent by the
 * browser, so the trail records who actually did it.
 */
export async function PATCH(req: NextRequest) {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const body = (await req.json()) as Record<string, unknown>;
  const id = body.id;

  if (typeof id !== "string" || id.length === 0) {
    return NextResponse.json({ error: "Missing feedback id" }, { status: 400 });
  }

  const update: Record<string, unknown> = {};

  if (body.status !== undefined) {
    const status = body.status as FeedbackStatus;
    if (!STATUSES.includes(status)) {
      return NextResponse.json({ error: `Invalid status: ${String(status)}` }, { status: 400 });
    }
    update.status = status;
  }

  if (body.admin_note !== undefined) {
    const note = body.admin_note;
    if (note !== null && typeof note !== "string") {
      return NextResponse.json({ error: "Invalid note" }, { status: 400 });
    }
    const trimmed = typeof note === "string" ? note.trim() : null;
    if (trimmed && trimmed.length > 4000) {
      return NextResponse.json({ error: "Note is too long" }, { status: 400 });
    }
    update.admin_note = trimmed || null;
  }

  if (Object.keys(update).length === 0) {
    return NextResponse.json({ error: "Nothing to update" }, { status: 400 });
  }

  update.handled_by = auth.userId;
  update.handled_at = new Date().toISOString();

  const { data, error } = await auth.adminClient
    .from("feedback")
    .update(update)
    .eq("id", id)
    .select("*")
    .single();

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }
  return NextResponse.json({ success: true, feedback: data });
}

/** Permanently removes a submission — spam, or a duplicate the user re-sent. */
export async function DELETE(req: NextRequest) {
  const auth = await requireAdmin();
  if ("error" in auth) return auth.error;

  const id = new URL(req.url).searchParams.get("id");
  if (!id) {
    return NextResponse.json({ error: "Missing feedback id" }, { status: 400 });
  }

  const { error } = await auth.adminClient.from("feedback").delete().eq("id", id);

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }
  return NextResponse.json({ success: true });
}
