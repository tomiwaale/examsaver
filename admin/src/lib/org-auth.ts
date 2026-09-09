import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";

const ROLE_ORDER = { viewer: 0, editor: 1, owner: 2 };

/**
 * Returns the caller's user id if they're a platform admin or hold at least
 * "editor" in this org, otherwise null. Also fetches the caller's own
 * Supabase session so callers that need to reach the Python backend can
 * forward its access token as a Bearer header.
 */
export async function assertOrgEditor(orgId: string): Promise<string | null> {
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return null;

  const { data: profile } = await supabase
    .from("profiles").select("role").eq("id", user.id).single();
  if ((profile as { role: string } | null)?.role === "admin") return user.id;

  const adminClient = createAdminClient();
  const { data: m } = await adminClient
    .from("organization_members").select("role")
    .eq("org_id", orgId).eq("user_id", user.id).not("accepted_at", "is", null).single();
  if (!m) return null;
  if ((ROLE_ORDER[(m as { role: "viewer" | "editor" | "owner" }).role] ?? -1) < ROLE_ORDER["editor"]) return null;
  return user.id;
}

/**
 * Returns the caller's user id if they're a platform admin or hold at least
 * [minRole] in this org, otherwise null.
 *
 * assertOrgEditor is the `editor` case of this, kept for its existing callers.
 */
export async function assertOrgRole(
  orgId: string,
  minRole: "viewer" | "editor" | "owner",
): Promise<string | null> {
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return null;

  const { data: profile } = await supabase
    .from("profiles").select("role").eq("id", user.id).single();
  if ((profile as { role: string } | null)?.role === "admin") return user.id;

  const adminClient = createAdminClient();
  const { data: m } = await adminClient
    .from("organization_members").select("role")
    .eq("org_id", orgId).eq("user_id", user.id).not("accepted_at", "is", null).single();
  if (!m) return null;

  const level = ROLE_ORDER[(m as { role: "viewer" | "editor" | "owner" }).role] ?? -1;
  return level < ROLE_ORDER[minRole] ? null : user.id;
}

/** The caller's own Supabase access token, to forward to the backend as Authorization: Bearer <token>. */
export async function getAccessToken(): Promise<string | null> {
  const supabase = await createServerSupabaseClient();
  const { data: { session } } = await supabase.auth.getSession();
  return session?.access_token ?? null;
}
