import { createAdminClient } from "@/lib/supabase/server";
import UsersTable from "./UsersTable";

export default async function UsersPage() {
  const supabase = createAdminClient();

  const { data: users } = await supabase
    .from("profiles")
    .select("id, display_name, avatar_url, role, is_banned, ban_reason, streak, created_at, plan, plan_status, current_period_end")
    .order("created_at", { ascending: false });

  // Fetch emails from auth.users via service role
  const { data: authUsers } = await supabase.auth.admin.listUsers({
    perPage: 1000,
  });

  const emailMap: Record<string, string> = {};
  authUsers?.users?.forEach((u) => {
    emailMap[u.id] = u.email ?? "";
  });

  const enriched = (users ?? []).map((u) => ({
    ...u,
    email: emailMap[u.id] ?? "",
  }));

  return <UsersTable initialUsers={enriched} />;
}
