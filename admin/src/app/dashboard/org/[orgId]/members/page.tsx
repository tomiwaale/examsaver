import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";
import Badge from "@/components/ui/Badge";
import { Crown, Users } from "lucide-react";
import type { OrganizationMember, OrgMemberRole } from "@/types/database";
import OrgMembersClient from "./OrgMembersClient";

const ROLE_META: Record<OrgMemberRole, { label: string; variant: "purple" | "info" | "default" }> = {
  owner:  { label: "Owner",  variant: "purple" },
  editor: { label: "Editor", variant: "info" },
  viewer: { label: "Viewer", variant: "default" },
};

export default async function OrgMembersPage({
  params,
}: {
  params: Promise<{ orgId: string }>;
}) {
  const { orgId } = await params;
  const supabase = createAdminClient();
  const authClient = await createServerSupabaseClient();

  const { data: { user } } = await authClient.auth.getUser();

  const { data: members } = await supabase
    .from("organization_members")
    .select("*, profiles(display_name, avatar_url, email)")
    .eq("org_id", orgId)
    .order("invited_at", { ascending: true });

  const { data: myMembership } = await supabase
    .from("organization_members")
    .select("role")
    .eq("org_id", orgId)
    .eq("user_id", user?.id ?? "")
    .single();

  const isOwner = (myMembership as { role: string } | null)?.role === "owner";
  const memberList = (members ?? []) as OrganizationMember[];

  return (
    <div className="space-y-6 max-w-3xl">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-2xl font-bold text-gray-900">Team Members</h1>
          <p className="text-sm text-gray-500 mt-1">
            People with access to this organization&apos;s dashboard
          </p>
        </div>
      </div>

      <div className="card overflow-hidden">
        {memberList.length === 0 ? (
          <div className="flex flex-col items-center justify-center py-16">
            <div className="w-14 h-14 bg-gray-100 rounded-2xl flex items-center justify-center mb-3">
              <Users className="w-7 h-7 text-gray-400" />
            </div>
            <p className="font-semibold text-gray-800">No members yet</p>
          </div>
        ) : (
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-gray-100 bg-gray-50">
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Member</th>
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Role</th>
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Status</th>
                <th className="text-left px-6 py-3 font-semibold text-gray-600">Joined</th>
                {isOwner && <th />}
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-50">
              {memberList.map((member) => {
                const profile = member.profiles as { display_name?: string; avatar_url?: string | null; email?: string } | null;
                const roleMeta = ROLE_META[member.role];
                const isAccepted = !!member.accepted_at;

                return (
                  <tr key={member.id} className="hover:bg-gray-50">
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3">
                        <div className="w-9 h-9 rounded-full bg-primary/10 flex items-center justify-center text-primary font-semibold text-sm flex-shrink-0">
                          {profile?.display_name?.[0]?.toUpperCase() ?? "?"}
                        </div>
                        <div>
                          <p className="font-medium text-gray-900">{profile?.display_name ?? "Pending"}</p>
                          <p className="text-xs text-gray-400">{profile?.email ?? ""}</p>
                        </div>
                      </div>
                    </td>
                    <td className="px-6 py-4">
                      <Badge variant={roleMeta.variant}>
                        {member.role === "owner" && <Crown className="w-3 h-3 inline mr-1" />}
                        {roleMeta.label}
                      </Badge>
                    </td>
                    <td className="px-6 py-4">
                      {isAccepted ? (
                        <Badge variant="success">Active</Badge>
                      ) : (
                        <Badge variant="warning">Invite Pending</Badge>
                      )}
                    </td>
                    <td className="px-6 py-4 text-gray-500">
                      {isAccepted && member.accepted_at
                        ? new Date(member.accepted_at).toLocaleDateString("en-GB", {
                            day: "numeric", month: "short", year: "numeric",
                          })
                        : "—"}
                    </td>
                    {isOwner && (
                      <td className="px-6 py-4 text-right">
                        {member.user_id !== user?.id && (
                          <OrgMembersClient orgId={orgId} memberId={member.id} />
                        )}
                      </td>
                    )}
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </div>

      {isOwner && (
        <div className="card p-6">
          <p className="text-sm text-gray-500">
            To invite new members, contact ExamSaver support or ask your platform administrator.
            Self-serve invites are coming soon.
          </p>
        </div>
      )}
    </div>
  );
}
