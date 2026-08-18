import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { headers } from "next/headers";
import { createServerSupabaseClient, createAdminClient } from "@/lib/supabase/server";
import DashboardShell from "./DashboardShell";
import { noindexMetadata } from "@/lib/seo";

export const metadata: Metadata = noindexMetadata("Dashboard");

export default async function DashboardLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();

  if (!user) redirect("/login");

  const { data: profile } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();

  const isPlatformAdmin = (profile as { role: string } | null)?.role === "admin";

  if (isPlatformAdmin) {
    return <DashboardShell>{children}</DashboardShell>;
  }

  // Prevent infinite redirect: if already on an org route, just render it
  const headersList = await headers();
  const pathname = headersList.get("x-pathname") ?? "";
  if (pathname.startsWith("/dashboard/org/")) {
    return <>{children}</>;
  }

  // Not a platform admin — check if they have any org membership (accepted) or a pending application
  const adminClient = createAdminClient();

  // Check accepted membership first
  const { data: membership } = await adminClient
    .from("organization_members")
    .select("org_id, organizations(status)")
    .eq("user_id", user.id)
    .not("accepted_at", "is", null)
    .limit(1)
    .single();

  if (membership) {
    const orgStatus = (membership.organizations as { status: string } | null)?.status;
    if (orgStatus === "pending" || orgStatus === "rejected") {
      redirect(`/pending-review?org=${membership.org_id}&status=${orgStatus}`);
    }
    redirect(`/dashboard/org/${membership.org_id}`);
  }

  redirect("/no-access");
}
