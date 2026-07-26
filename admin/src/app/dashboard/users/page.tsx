import { createAdminClient } from "@/lib/supabase/server";
import UsersTable from "./UsersTable";

export default async function UsersPage() {
  const supabase = createAdminClient();

  const { data: users } = await supabase
    .from("profiles")
    .select("id, display_name, avatar_url, role, is_banned, ban_reason, streak, xp, created_at, plan, plan_status, current_period_end, email, phone")
    .order("created_at", { ascending: false });

  const enriched = (users ?? []).map((u) => ({
    ...u,
    email: u.email ?? "",
  }));

  return <UsersTable initialUsers={enriched} />;
}
