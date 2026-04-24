"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import Badge from "@/components/ui/Badge";
import { Loader2, UserPlus, Trash2, Mail, Crown, Edit2, Check, X, AlertTriangle, CheckCircle2, XCircle } from "lucide-react";
import type { Organization, OrganizationMember, OrgMemberRole, OrgStatus } from "@/types/database";

const ROLE_META: Record<OrgMemberRole, { label: string; variant: "purple" | "info" | "default" }> = {
  owner:  { label: "Owner",  variant: "purple" },
  editor: { label: "Editor", variant: "info" },
  viewer: { label: "Viewer", variant: "default" },
};

const STATUS_LABELS: OrgStatus[] = ["active", "suspended", "archived", "pending", "rejected"];

interface Props {
  org: Organization;
  members: OrganizationMember[];
}

export default function OrgDetailClient({ org, members: initialMembers }: Props) {
  const router = useRouter();
  const [members, setMembers] = useState(initialMembers);
  const [loading, setLoading] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Invite state
  const [inviteEmail, setInviteEmail] = useState("");
  const [inviteRole, setInviteRole] = useState<OrgMemberRole>("editor");
  const [inviting, setInviting] = useState(false);
  const [inviteError, setInviteError] = useState<string | null>(null);
  const [inviteSuccess, setInviteSuccess] = useState<string | null>(null);

  // Delete org state
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [deleteSlug, setDeleteSlug] = useState("");
  const [deleting, setDeleting] = useState(false);
  const [deleteError, setDeleteError] = useState<string | null>(null);

  async function handleDeleteOrg() {
    setDeleting(true);
    setDeleteError(null);
    try {
      const res = await fetch(`/api/admin/organizations/${org.id}`, { method: "DELETE" });
      if (!res.ok) {
        const data = await res.json();
        throw new Error(data.error ?? "Failed to delete");
      }
      router.push("/dashboard/organizations");
    } catch (err) {
      setDeleteError(err instanceof Error ? err.message : "Failed to delete");
      setDeleting(false);
    }
  }

  // Edit org info state
  const [editing, setEditing] = useState(false);
  const [editStatus, setEditStatus] = useState<OrgStatus>(org.status);
  const [editName, setEditName] = useState(org.name);
  const [editContact, setEditContact] = useState(org.contact_email);
  const [editAffiliated, setEditAffiliated] = useState(org.affiliated_institution ?? "");
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState<string | null>(null);

  async function handleInvite(e: React.FormEvent) {
    e.preventDefault();
    setInviteError(null);
    setInviteSuccess(null);
    setInviting(true);

    try {
      const res = await fetch(`/api/admin/organizations/${org.id}/members`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ email: inviteEmail, role: inviteRole }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Failed to invite member");

      setInviteSuccess(`Invite sent to ${inviteEmail}`);
      setInviteEmail("");
      router.refresh();
    } catch (err) {
      setInviteError(err instanceof Error ? err.message : "Failed to invite");
    } finally {
      setInviting(false);
    }
  }

  async function handleRemoveMember(memberId: string) {
    setLoading(memberId);
    setError(null);

    try {
      const res = await fetch(`/api/admin/organizations/${org.id}/members/${memberId}`, {
        method: "DELETE",
      });
      if (!res.ok) {
        const data = await res.json();
        throw new Error(data.error ?? "Failed to remove member");
      }
      setMembers((m) => m.filter((mem) => mem.id !== memberId));
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to remove");
    } finally {
      setLoading(null);
    }
  }

  async function handleSaveOrg() {
    setSaveError(null);
    setSaving(true);

    try {
      const res = await fetch(`/api/admin/organizations/${org.id}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          name: editName,
          contact_email: editContact,
          affiliated_institution: editAffiliated || null,
          status: editStatus,
        }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Failed to save");

      setEditing(false);
      router.refresh();
    } catch (err) {
      setSaveError(err instanceof Error ? err.message : "Failed to save");
    } finally {
      setSaving(false);
    }
  }

  // Approve / reject handlers (for pending orgs)
  async function handleApprove() {
    setSaving(true);
    setSaveError(null);
    try {
      const res = await fetch(`/api/admin/organizations/${org.id}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ status: "active" }),
      });
      if (!res.ok) {
        const data = await res.json();
        throw new Error(data.error ?? "Failed to approve");
      }
      router.refresh();
    } catch (err) {
      setSaveError(err instanceof Error ? err.message : "Failed to approve");
    } finally {
      setSaving(false);
    }
  }

  async function handleReject() {
    setSaving(true);
    setSaveError(null);
    try {
      const res = await fetch(`/api/admin/organizations/${org.id}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ status: "rejected" }),
      });
      if (!res.ok) {
        const data = await res.json();
        throw new Error(data.error ?? "Failed to reject");
      }
      router.refresh();
    } catch (err) {
      setSaveError(err instanceof Error ? err.message : "Failed to reject");
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="space-y-6">
      {/* Pending review action card */}
      {org.status === "pending" && (
        <div className="rounded-xl border-2 border-amber-300 bg-amber-50 p-6 space-y-4">
          <div className="flex items-start gap-3">
            <div className="w-9 h-9 bg-amber-100 rounded-xl flex items-center justify-center flex-shrink-0">
              <AlertTriangle className="w-5 h-5 text-amber-600" />
            </div>
            <div className="flex-1 min-w-0">
              <p className="text-sm font-semibold text-amber-800">Pending review</p>
              <p className="text-xs text-amber-600 mt-0.5">
                This organisation applied via self-serve registration and is waiting for your approval.
              </p>
            </div>
          </div>

          {/* Application details */}
          <dl className="grid grid-cols-2 gap-3 text-sm bg-white rounded-xl p-4 border border-amber-100">
            {[
              { label: "Contact person", value: (org as Organization & { contact_person?: string }).contact_person ?? "—" },
              { label: "Contact email",  value: org.contact_email },
              { label: "Affiliated",     value: org.affiliated_institution ?? "—" },
              { label: "Type",           value: org.type.replace(/_/g, " ") },
            ].map(({ label, value }) => (
              <div key={label}>
                <dt className="text-xs font-medium text-gray-400 uppercase tracking-wide">{label}</dt>
                <dd className="mt-0.5 text-gray-800 font-medium">{value}</dd>
              </div>
            ))}
            {(org as Organization & { description?: string }).description && (
              <div className="col-span-2">
                <dt className="text-xs font-medium text-gray-400 uppercase tracking-wide">Description</dt>
                <dd className="mt-0.5 text-gray-700">{(org as Organization & { description?: string }).description}</dd>
              </div>
            )}
          </dl>

          {saveError && (
            <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{saveError}</p>
          )}

          <div className="flex items-center gap-3">
            <button
              onClick={handleApprove}
              disabled={saving}
              className="inline-flex items-center gap-2 bg-green-600 text-white px-5 py-2.5 rounded-xl text-sm font-semibold hover:bg-green-700 transition-colors disabled:opacity-50"
            >
              {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <CheckCircle2 className="w-4 h-4" />}
              Approve
            </button>
            <button
              onClick={handleReject}
              disabled={saving}
              className="inline-flex items-center gap-2 border border-red-300 text-red-700 px-5 py-2.5 rounded-xl text-sm font-semibold hover:bg-red-50 transition-colors disabled:opacity-50"
            >
              {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <XCircle className="w-4 h-4" />}
              Reject
            </button>
          </div>
        </div>
      )}

      {/* Org info card */}
      <div className="card p-6 space-y-4">
        <div className="flex items-center justify-between">
          <h2 className="text-base font-semibold text-gray-900">Organization Details</h2>
          {!editing && (
            <button
              onClick={() => setEditing(true)}
              className="inline-flex items-center gap-1.5 text-sm text-primary font-medium hover:underline"
            >
              <Edit2 className="w-3.5 h-3.5" /> Edit
            </button>
          )}
        </div>

        {editing ? (
          <div className="space-y-4">
            <div>
              <label className="block text-xs font-medium text-gray-500 mb-1">Name</label>
              <input
                value={editName}
                onChange={(e) => setEditName(e.target.value)}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30"
              />
            </div>
            <div>
              <label className="block text-xs font-medium text-gray-500 mb-1">Contact Email</label>
              <input
                type="email"
                value={editContact}
                onChange={(e) => setEditContact(e.target.value)}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30"
              />
            </div>
            <div>
              <label className="block text-xs font-medium text-gray-500 mb-1">Affiliated Institution</label>
              <input
                value={editAffiliated}
                onChange={(e) => setEditAffiliated(e.target.value)}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30"
              />
            </div>
            <div>
              <label className="block text-xs font-medium text-gray-500 mb-1">Status</label>
              <select
                value={editStatus}
                onChange={(e) => setEditStatus(e.target.value as OrgStatus)}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 bg-white"
              >
                {STATUS_LABELS.map((s) => (
                  <option key={s} value={s}>{s.charAt(0).toUpperCase() + s.slice(1)}</option>
                ))}
              </select>
            </div>

            {saveError && (
              <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{saveError}</p>
            )}

            <div className="flex items-center gap-2">
              <button
                onClick={handleSaveOrg}
                disabled={saving}
                className="inline-flex items-center gap-1.5 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 disabled:opacity-50"
              >
                {saving ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Check className="w-3.5 h-3.5" />}
                Save
              </button>
              <button
                onClick={() => { setEditing(false); setSaveError(null); }}
                className="inline-flex items-center gap-1.5 text-gray-600 px-4 py-2 rounded-xl text-sm font-medium hover:bg-gray-100"
              >
                <X className="w-3.5 h-3.5" /> Cancel
              </button>
            </div>
          </div>
        ) : (
          <dl className="grid grid-cols-2 gap-4 text-sm">
            {[
              { label: "Slug",           value: org.slug },
              { label: "Contact Email",  value: org.contact_email },
              { label: "Contact Person", value: (org as Organization & { contact_person?: string }).contact_person ?? "—" },
              { label: "Affiliated",     value: org.affiliated_institution ?? "—" },
              { label: "Created",        value: new Date(org.created_at).toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric" }) },
            ].map(({ label, value }) => (
              <div key={label}>
                <dt className="text-xs font-medium text-gray-400 uppercase tracking-wide">{label}</dt>
                <dd className="mt-0.5 text-gray-800 font-medium">{value}</dd>
              </div>
            ))}
          </dl>
        )}
      </div>

      {/* Members */}
      <div className="card p-6 space-y-4">
        <div className="flex items-center justify-between">
          <h2 className="text-base font-semibold text-gray-900">
            Members <span className="text-gray-400 font-normal ml-1">({members.length})</span>
          </h2>
        </div>

        {error && (
          <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{error}</p>
        )}

        {members.length === 0 ? (
          <p className="text-sm text-gray-400 py-4 text-center">No members yet. Invite the first one below.</p>
        ) : (
          <div className="divide-y divide-gray-50">
            {members.map((member) => {
              const profile = member.profiles as { display_name?: string; avatar_url?: string | null; email?: string } | null;
              const roleMeta = ROLE_META[member.role];
              const isAccepted = !!member.accepted_at;

              return (
                <div key={member.id} className="flex items-center gap-3 py-3">
                  <div className="w-9 h-9 rounded-full bg-primary/10 flex items-center justify-center flex-shrink-0 text-primary font-semibold text-sm">
                    {profile?.display_name?.[0]?.toUpperCase() ?? "?"}
                  </div>
                  <div className="flex-1 min-w-0">
                    <p className="text-sm font-medium text-gray-900 truncate">
                      {profile?.display_name ?? profile?.email ?? "Pending invite"}
                    </p>
                    <p className="text-xs text-gray-400 truncate">{profile?.email ?? ""}</p>
                  </div>
                  <div className="flex items-center gap-2">
                    <Badge variant={roleMeta.variant}>
                      {member.role === "owner" && <Crown className="w-3 h-3 inline mr-1" />}
                      {roleMeta.label}
                    </Badge>
                    {!isAccepted && (
                      <Badge variant="warning">Pending</Badge>
                    )}
                  </div>
                  <button
                    onClick={() => handleRemoveMember(member.id)}
                    disabled={loading === member.id}
                    className="w-8 h-8 flex items-center justify-center rounded-lg text-gray-400 hover:text-red-500 hover:bg-red-50 transition-colors disabled:opacity-40"
                    title="Remove member"
                  >
                    {loading === member.id ? (
                      <Loader2 className="w-4 h-4 animate-spin" />
                    ) : (
                      <Trash2 className="w-4 h-4" />
                    )}
                  </button>
                </div>
              );
            })}
          </div>
        )}

        {/* Invite form */}
        <div className="border-t border-gray-100 pt-4">
          <p className="text-sm font-semibold text-gray-700 mb-3 flex items-center gap-2">
            <UserPlus className="w-4 h-4 text-primary" />
            Invite Member
          </p>
          <form onSubmit={handleInvite} className="flex items-end gap-3 flex-wrap">
            <div className="flex-1 min-w-[200px]">
              <label className="block text-xs text-gray-500 mb-1">Email address</label>
              <div className="flex items-center border border-gray-200 rounded-xl overflow-hidden focus-within:ring-2 focus-within:ring-primary/30">
                <Mail className="w-4 h-4 text-gray-400 ml-3 flex-shrink-0" />
                <input
                  type="email"
                  value={inviteEmail}
                  onChange={(e) => setInviteEmail(e.target.value)}
                  placeholder="colleague@org.com"
                  required
                  className="flex-1 px-3 py-2.5 text-sm focus:outline-none"
                />
              </div>
            </div>
            <div>
              <label className="block text-xs text-gray-500 mb-1">Role</label>
              <select
                value={inviteRole}
                onChange={(e) => setInviteRole(e.target.value as OrgMemberRole)}
                className="border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 bg-white"
              >
                <option value="owner">Owner</option>
                <option value="editor">Editor</option>
                <option value="viewer">Viewer</option>
              </select>
            </div>
            <button
              type="submit"
              disabled={inviting}
              className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-50"
            >
              {inviting ? <Loader2 className="w-4 h-4 animate-spin" /> : <UserPlus className="w-4 h-4" />}
              Invite
            </button>
          </form>

          {inviteError && (
            <p className="text-sm text-red-600 mt-2">{inviteError}</p>
          )}
          {inviteSuccess && (
            <p className="text-sm text-green-600 mt-2">{inviteSuccess}</p>
          )}
        </div>
      </div>

      {/* Danger zone */}
      <div className="card border border-red-100 p-6 space-y-5">
        <h2 className="text-base font-semibold text-red-700">Danger Zone</h2>

        {/* Suspend / Reactivate */}
        <div className="flex items-center justify-between gap-4 py-3 border-b border-red-50">
          <div>
            <p className="text-sm font-medium text-gray-800">
              {org.status === "suspended" ? "Reactivate organization" : "Suspend organization"}
            </p>
            <p className="text-xs text-gray-400 mt-0.5">
              {org.status === "suspended"
                ? "Restore access for all members."
                : "Blocks all members from accessing their dashboard."}
            </p>
          </div>
          {org.status === "active" && (
            <button
              onClick={async () => {
                setSaving(true);
                await fetch(`/api/admin/organizations/${org.id}`, {
                  method: "PATCH",
                  headers: { "Content-Type": "application/json" },
                  body: JSON.stringify({ status: "suspended" }),
                });
                setSaving(false);
                router.refresh();
              }}
              disabled={saving}
              className="flex-shrink-0 px-4 py-2 border border-amber-300 text-amber-700 rounded-xl text-sm font-medium hover:bg-amber-50 transition-colors disabled:opacity-50"
            >
              Suspend
            </button>
          )}
          {org.status === "suspended" && (
            <button
              onClick={async () => {
                setSaving(true);
                await fetch(`/api/admin/organizations/${org.id}`, {
                  method: "PATCH",
                  headers: { "Content-Type": "application/json" },
                  body: JSON.stringify({ status: "active" }),
                });
                setSaving(false);
                router.refresh();
              }}
              disabled={saving}
              className="flex-shrink-0 px-4 py-2 border border-green-300 text-green-700 rounded-xl text-sm font-medium hover:bg-green-50 transition-colors disabled:opacity-50"
            >
              Reactivate
            </button>
          )}
        </div>

        {/* Delete */}
        <div className="flex items-start justify-between gap-4">
          <div>
            <p className="text-sm font-medium text-gray-800">Delete organization</p>
            <p className="text-xs text-gray-400 mt-0.5">
              Permanently removes the org, all competitions, questions, and results. Cannot be undone.
            </p>
          </div>
          {!confirmDelete && (
            <button
              onClick={() => { setConfirmDelete(true); setDeleteError(null); }}
              className="flex-shrink-0 inline-flex items-center gap-1.5 px-4 py-2 bg-red-600 text-white rounded-xl text-sm font-medium hover:bg-red-700 transition-colors"
            >
              <Trash2 className="w-3.5 h-3.5" /> Delete
            </button>
          )}
        </div>

        {confirmDelete && (
          <div className="rounded-xl border border-red-200 bg-red-50 p-4 space-y-3">
            <div className="flex items-start gap-2 text-sm text-red-700">
              <AlertTriangle className="w-4 h-4 flex-shrink-0 mt-0.5" />
              <p>
                This will permanently delete <strong>{org.name}</strong> and all associated
                competitions, questions, participants, and results.
                Type <strong className="font-mono">{org.slug}</strong> to confirm.
              </p>
            </div>
            <input
              value={deleteSlug}
              onChange={(e) => setDeleteSlug(e.target.value)}
              placeholder={org.slug}
              className="w-full border border-red-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-red-300 bg-white font-mono"
            />
            {deleteError && (
              <p className="text-sm text-red-700 bg-red-100 rounded-lg px-3 py-2">{deleteError}</p>
            )}
            <div className="flex gap-2">
              <button
                onClick={handleDeleteOrg}
                disabled={deleting || deleteSlug !== org.slug}
                className="flex-1 py-2.5 bg-red-600 text-white rounded-xl font-semibold text-sm hover:bg-red-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
              >
                {deleting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Trash2 className="w-4 h-4" />}
                Delete permanently
              </button>
              <button
                onClick={() => { setConfirmDelete(false); setDeleteSlug(""); setDeleteError(null); }}
                disabled={deleting}
                className="flex-1 py-2.5 border border-gray-200 text-gray-700 rounded-xl font-medium text-sm hover:bg-gray-50 transition-colors disabled:opacity-50"
              >
                Cancel
              </button>
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
