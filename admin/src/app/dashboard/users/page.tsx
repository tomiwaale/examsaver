import { createAdminClient } from "@/lib/supabase/server";
import UsersTable from "./UsersTable";

export default async function UsersPage() {
  const supabase = createAdminClient();

  const [usersResult, engagementResult] = await Promise.all([
    supabase
      .from("profiles")
      .select("id, display_name, avatar_url, role, is_banned, ban_reason, streak, xp, created_at, plan, plan_status, current_period_end, email, phone, last_seen_at")
      .order("created_at", { ascending: false }),
    supabase.rpc("admin_user_engagement_statuses"),
  ]);

  const users = usersResult.data;
  const engagedByUser = new Map(
    ((engagementResult.data ?? []) as { user_id: string; has_engaged: boolean }[])
      .map((row) => [row.user_id, row.has_engaged])
  );

  const enriched = (users ?? []).map((u) => ({
    ...u,
    email: u.email ?? "",
    last_seen_at: u.last_seen_at ?? null,
    // Do not mislabel everyone as inactive during a deployment where the UI
    // arrives before migration 116. The engagement filters simply return no
    // unknown rows until the migration is present.
    has_engaged: engagementResult.error ? null : engagedByUser.get(u.id) ?? false,
  }));

  return <UsersTable initialUsers={enriched} />;
}
