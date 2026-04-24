import { notFound } from "next/navigation";
import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/server";
import { ArrowLeft, Building2 } from "lucide-react";
import Badge from "@/components/ui/Badge";
import type { Organization, OrganizationMember, OrgStatus } from "@/types/database";
import OrgDetailClient from "./OrgDetailClient";

const STATUS_META: Record<OrgStatus, { label: string; variant: "success" | "warning" | "default" | "info" | "danger" }> = {
  active:    { label: "Active",    variant: "success" },
  suspended: { label: "Suspended", variant: "warning" },
  archived:  { label: "Archived",  variant: "default" },
  pending:   { label: "Pending",   variant: "info" },
  rejected:  { label: "Rejected",  variant: "danger" },
};

const TYPE_LABELS: Record<string, string> = {
  university_association: "University Association",
  department:             "Department",
  faculty:                "Faculty",
  secondary_school:       "Secondary School",
  tutorial_center:        "Tutorial Center",
  other:                  "Other",
};

export default async function OrgDetailPage({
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

  if (!org) notFound();

  const { data: members } = await supabase
    .from("organization_members")
    .select("*, profiles(display_name, avatar_url, email)")
    .eq("org_id", orgId)
    .order("invited_at", { ascending: true });

  const organization = org as Organization;
  const memberList = (members ?? []) as OrganizationMember[];
  const statusMeta = STATUS_META[organization.status];

  return (
    <div className="space-y-6 max-w-4xl">
      {/* Header */}
      <div className="flex items-start gap-3">
        <Link
          href="/dashboard/organizations"
          className="mt-1 w-9 h-9 flex items-center justify-center rounded-xl bg-gray-100 hover:bg-gray-200 transition-colors flex-shrink-0"
        >
          <ArrowLeft className="w-4 h-4 text-gray-600" />
        </Link>
        <div className="flex-1 min-w-0">
          <div className="flex items-center gap-3 flex-wrap">
            {organization.logo_url ? (
              // eslint-disable-next-line @next/next/no-img-element
              <img
                src={organization.logo_url}
                alt={organization.name}
                className="w-10 h-10 rounded-xl object-cover flex-shrink-0"
              />
            ) : (
              <div className="w-10 h-10 bg-primary/10 rounded-xl flex items-center justify-center flex-shrink-0">
                <Building2 className="w-5 h-5 text-primary" />
              </div>
            )}
            <div>
              <div className="flex items-center gap-2">
                <h1 className="text-2xl font-bold text-gray-900">{organization.name}</h1>
                <Badge variant={statusMeta.variant}>{statusMeta.label}</Badge>
              </div>
              <p className="text-sm text-gray-500">
                {TYPE_LABELS[organization.type] ?? organization.type}
                {organization.affiliated_institution ? ` · ${organization.affiliated_institution}` : ""}
              </p>
            </div>
          </div>
        </div>
      </div>

      {/* Client component handles all the interactive parts */}
      <OrgDetailClient org={organization} members={memberList} />
    </div>
  );
}
