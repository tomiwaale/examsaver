import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";
import { purgeUserStorage } from "@/lib/purge-user-storage";

/**
 * Permanently delete a user account.
 *
 * Deletion must go through the Auth admin API with the service-role key: the
 * profiles row is a child of auth.users (ON DELETE CASCADE), so removing the
 * profile alone would leave a live auth account behind. RLS also denies DELETE
 * on profiles outright, which is why the old client-side delete silently
 * removed nothing.
 */
export async function DELETE(
  _req: NextRequest,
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
      .select("role, email")
      .eq("id", user.id)
      .single();

    if (callerProfile?.role !== "admin") {
      return NextResponse.json({ error: "Admin access required" }, { status: 403 });
    }

    if (userId === user.id) {
      return NextResponse.json(
        { error: "You cannot delete your own account from the dashboard." },
        { status: 400 }
      );
    }

    // Capture identifying details before they cascade away
    const { data: targetProfile } = await adminClient
      .from("profiles")
      .select("email, display_name, role, plan")
      .eq("id", userId)
      .single();

    if (!targetProfile) {
      return NextResponse.json({ error: "User not found" }, { status: 404 });
    }

    const { error: deleteError } = await adminClient.auth.admin.deleteUser(userId);
    if (deleteError) {
      console.error("Admin user delete error:", deleteError);
      return NextResponse.json(
        { error: `Failed to delete account: ${deleteError.message}` },
        { status: 500 }
      );
    }

    // Storage is not covered by the Postgres cascade — sweep it separately.
    const storage = await purgeUserStorage(adminClient, userId);
    if (storage.errors.length > 0) {
      console.error("Orphaned storage after user delete:", userId, storage.errors);
    }

    await adminClient.from("admin_audit_log").insert({
      admin_id: user.id,
      admin_email: callerProfile.email ?? null,
      action: "user_deleted",
      target_user_id: userId,
      target_email: targetProfile.email ?? null,
      metadata: {
        display_name: targetProfile.display_name ?? null,
        role: targetProfile.role ?? null,
        plan: targetProfile.plan ?? null,
        storage_files_removed: storage.removed,
        storage_errors: storage.errors.length > 0 ? storage.errors : null,
      },
    });

    return NextResponse.json({ success: true, user_id: userId });
  } catch (err) {
    console.error("Admin user delete error:", err);
    return NextResponse.json({ error: "Internal server error" }, { status: 500 });
  }
}
