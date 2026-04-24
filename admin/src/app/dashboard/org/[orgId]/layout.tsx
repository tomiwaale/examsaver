import { redirect } from "next/navigation";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";
import OrgShell from "./OrgShell";
import type { Organization } from "@/types/database";

export default async function OrgDashboardLayout({
  children,
  params,
}: {
  children: React.ReactNode;
  params: Promise<{ orgId: string }>;
}) {
  const { orgId } = await params;
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();

  if (!user) redirect("/login");

  const adminClient = createAdminClient();

  // Verify this user is a member of this org
  const { data: membership } = await adminClient
    .from("organization_members")
    .select("role")
    .eq("org_id", orgId)
    .eq("user_id", user.id)
    .not("accepted_at", "is", null)
    .single();

  // Platform admins can always access any org
  const { data: profile } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();

  const isPlatformAdmin = (profile as { role: string } | null)?.role === "admin";

  if (!membership && !isPlatformAdmin) {
    redirect("/no-access");
  }

  // Fetch org details for the shell
  const { data: org } = await adminClient
    .from("organizations")
    .select("*")
    .eq("id", orgId)
    .single();

  if (!org) redirect("/no-access");

  const memberRole = membership?.role ?? (isPlatformAdmin ? "owner" : null);

  return (
    <OrgShell org={org as Organization} memberRole={memberRole}>
      {children}
    </OrgShell>
  );
}
