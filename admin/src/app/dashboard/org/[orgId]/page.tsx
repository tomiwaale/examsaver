import { createAdminClient } from "@/lib/supabase/server";
import { Trophy, Users, Calendar } from "lucide-react";
import type { Organization } from "@/types/database";

export default async function OrgOverviewPage({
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

  const { data: memberCounts } = await supabase
    .from("organization_members")
    .select("id")
    .eq("org_id", orgId);

  const organization = org as Organization;
  const memberCount = (memberCounts ?? []).length;

  return (
    <div className="space-y-6">
      {/* Welcome header */}
      <div>
        <h1 className="text-2xl font-bold text-gray-900">Welcome, {organization.name}</h1>
        <p className="text-sm text-gray-500 mt-1">
          Your organization dashboard on ExamSaver
        </p>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
        <div className="card p-5">
          <div className="flex items-center gap-3 mb-3">
            <div className="w-9 h-9 bg-purple-100 rounded-xl flex items-center justify-center">
              <Trophy className="w-4 h-4 text-purple-600" />
            </div>
            <span className="text-sm font-medium text-gray-600">Competitions</span>
          </div>
          <p className="text-3xl font-bold text-gray-900">0</p>
          <p className="text-xs text-gray-400 mt-1">None created yet</p>
        </div>

        <div className="card p-5">
          <div className="flex items-center gap-3 mb-3">
            <div className="w-9 h-9 bg-blue-100 rounded-xl flex items-center justify-center">
              <Users className="w-4 h-4 text-blue-600" />
            </div>
            <span className="text-sm font-medium text-gray-600">Team Members</span>
          </div>
          <p className="text-3xl font-bold text-gray-900">{memberCount}</p>
          <p className="text-xs text-gray-400 mt-1">With dashboard access</p>
        </div>

        <div className="card p-5">
          <div className="flex items-center gap-3 mb-3">
            <div className="w-9 h-9 bg-green-100 rounded-xl flex items-center justify-center">
              <Calendar className="w-4 h-4 text-green-600" />
            </div>
            <span className="text-sm font-medium text-gray-600">Since</span>
          </div>
          <p className="text-xl font-bold text-gray-900">
            {new Date(organization.created_at).toLocaleDateString("en-GB", {
              month: "short",
              year: "numeric",
            })}
          </p>
          <p className="text-xs text-gray-400 mt-1">Member since</p>
        </div>
      </div>

      {/* Coming soon card */}
      <div className="card p-8 flex flex-col items-center justify-center text-center border-2 border-dashed border-gray-200">
        <div className="w-14 h-14 bg-primary/10 rounded-2xl flex items-center justify-center mb-4">
          <Trophy className="w-7 h-7 text-primary" />
        </div>
        <h2 className="text-lg font-bold text-gray-900 mb-2">Competitions Coming Soon</h2>
        <p className="text-sm text-gray-500 max-w-sm">
          You&apos;ll be able to create quiz competitions, upload your question bank, invite students,
          and see live leaderboards — all from this dashboard.
        </p>
        <p className="text-xs text-gray-400 mt-4">
          We&apos;ll notify you at{" "}
          <span className="font-medium text-gray-600">{organization.contact_email}</span> when it&apos;s ready.
        </p>
      </div>
    </div>
  );
}
