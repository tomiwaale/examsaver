import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/server";
import { Plus, Building2, Clock } from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import type { Organization, OrgStatus } from "@/types/database";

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

export default async function OrganizationsPage() {
  const supabase = createAdminClient();

  const { data: orgs } = await supabase
    .from("organizations")
    .select("*")
    .order("created_at", { ascending: false });

  // Member counts per org
  const { data: memberCounts } = await supabase
    .from("organization_members")
    .select("org_id");

  const countMap: Record<string, number> = {};
  for (const row of (memberCounts ?? [])) {
    countMap[row.org_id] = (countMap[row.org_id] ?? 0) + 1;
  }

  const organizations = (orgs ?? []) as Organization[];
  const pendingOrgs = organizations.filter((o) => o.status === "pending");

  return (
    <div className="space-y-6">
      {/* Header */}
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-2xl font-bold text-gray-900">Organizations</h1>
          <p className="text-sm text-gray-500 mt-1">
            Institution accounts that can host quiz competitions
          </p>
        </div>
        <Link
          href="/dashboard/organizations/new"
          className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
        >
          <Plus className="w-4 h-4" />
          New Organization
        </Link>
      </div>

      {/* Pending applications banner */}
      {pendingOrgs.length > 0 && (
        <div className="rounded-xl border border-amber-200 bg-amber-50 px-5 py-4 flex items-center gap-4">
          <div className="w-9 h-9 bg-amber-100 rounded-xl flex items-center justify-center flex-shrink-0">
            <Clock className="w-5 h-5 text-amber-600" />
          </div>
          <div className="flex-1 min-w-0">
            <p className="text-sm font-semibold text-amber-800">
              {pendingOrgs.length} application{pendingOrgs.length > 1 ? "s" : ""} pending review
            </p>
            <p className="text-xs text-amber-600 mt-0.5">
              {pendingOrgs.map((o) => o.name).join(", ")}
            </p>
          </div>
        </div>
      )}

      {/* Stats row */}
      <div className="grid grid-cols-4 gap-4">
        {[
          { label: "Total",     value: organizations.length },
          { label: "Active",    value: organizations.filter((o) => o.status === "active").length },
          { label: "Pending",   value: pendingOrgs.length },
          { label: "Suspended", value: organizations.filter((o) => o.status === "suspended").length },
        ].map((s) => (
          <div key={s.label} className="card p-4">
            <p className="text-2xl font-bold text-gray-900">{s.value}</p>
            <p className="text-sm text-gray-500 mt-0.5">{s.label}</p>
          </div>
        ))}
      </div>

      {/* Table */}
      <div className="card overflow-hidden">
        {organizations.length === 0 ? (
          <EmptyState
            icon={Building2}
            title="No organizations yet"
            description="Create your first organization to onboard a pilot partner like UCMSA."
          />
        ) : (
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-gray-100 bg-gray-50">
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Organization</th>
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Type</th>
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Members</th>
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Status</th>
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Created</th>
                <th />
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-50">
              {organizations.map((org) => {
                const meta = STATUS_META[org.status];
                return (
                  <tr key={org.id} className="hover:bg-gray-50 transition-colors">
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3">
                        {org.logo_url ? (
                          // eslint-disable-next-line @next/next/no-img-element
                          <img
                            src={org.logo_url}
                            alt={org.name}
                            className="w-9 h-9 rounded-xl object-cover flex-shrink-0"
                          />
                        ) : (
                          <div className="w-9 h-9 bg-primary/10 rounded-xl flex items-center justify-center flex-shrink-0">
                            <Building2 className="w-4 h-4 text-primary" />
                          </div>
                        )}
                        <div>
                          <p className="font-medium text-gray-900">{org.name}</p>
                          <p className="text-xs text-gray-400">{org.affiliated_institution ?? org.contact_email}</p>
                        </div>
                      </div>
                    </td>
                    <td className="px-6 py-4 text-gray-600">
                      {TYPE_LABELS[org.type] ?? org.type}
                    </td>
                    <td className="px-6 py-4 text-gray-600">
                      {countMap[org.id] ?? 0}
                    </td>
                    <td className="px-6 py-4">
                      <Badge variant={meta.variant}>{meta.label}</Badge>
                    </td>
                    <td className="px-6 py-4 text-gray-500">
                      {new Date(org.created_at).toLocaleDateString("en-GB", {
                        day: "numeric", month: "short", year: "numeric",
                      })}
                    </td>
                    <td className="px-6 py-4 text-right">
                      <Link
                        href={`/dashboard/organizations/${org.id}`}
                        className="text-primary text-sm font-medium hover:underline"
                      >
                        Manage
                      </Link>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </div>
    </div>
  );
}
