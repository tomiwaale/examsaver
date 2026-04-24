import { createAdminClient } from "@/lib/supabase/server";
import type { Organization } from "@/types/database";
import SettingsClient from "./SettingsClient";

export default async function SettingsPage({
  params,
}: {
  params: Promise<{ orgId: string }>;
}) {
  const { orgId } = await params;
  const supabase = createAdminClient();

  const { data: org } = await supabase
    .from("organizations")
    .select("*")
    .eq("id", orgId)
    .single();

  if (!org) return null;

  const o = org as Organization & { contact_person?: string; description?: string };

  return (
    <SettingsClient
      initial={{
        slug: o.slug,
        name: o.name,
        contact_email: o.contact_email,
        contact_person: o.contact_person ?? "",
        affiliated_institution: o.affiliated_institution ?? "",
        description: o.description ?? "",
        logo_url: o.logo_url ?? "",
      }}
    />
  );
}
