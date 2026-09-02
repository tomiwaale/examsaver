import { NextResponse } from "next/server";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";
import { purgeUserStorage } from "@/lib/purge-user-storage";

export async function POST() {
  const supabase = await createServerSupabaseClient();
  const { data: { user }, error: sessionError } = await supabase.auth.getUser();

  if (sessionError || !user) {
    return NextResponse.json({ error: "Not authenticated." }, { status: 401 });
  }

  try {
    const admin = createAdminClient();
    const { error } = await admin.auth.admin.deleteUser(user.id);
    if (error) throw error;

    // Storage is not covered by the Postgres cascade — sweep it separately.
    // Best-effort: the account is already gone, so leftover files should not
    // turn a successful deletion into an error for the user.
    const storage = await purgeUserStorage(admin, user.id);
    if (storage.errors.length > 0) {
      console.error("Orphaned storage after account delete:", user.id, storage.errors);
    }
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : "Unknown error";
    return NextResponse.json({ error: `Failed to delete account: ${message}` }, { status: 500 });
  }

  return NextResponse.json({ success: true });
}
