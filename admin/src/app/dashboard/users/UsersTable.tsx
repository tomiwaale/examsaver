"use client";

import { useState } from "react";
import { Search, Ban, CheckCircle, Shield, UserX, Trash2 } from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import { formatDate, cn } from "@/lib/utils";
import { createClient } from "@/lib/supabase/client";
import type { Profile } from "@/types/database";

type UserRow = Profile & { email: string; streak: number };

interface Props {
  initialUsers: UserRow[];
}

export default function UsersTable({ initialUsers }: Props) {
  const [users, setUsers] = useState<UserRow[]>(initialUsers);
  const [search, setSearch] = useState("");
  const [filter, setFilter] = useState<"all" | "admin" | "banned">("all");
  const [actionLoading, setActionLoading] = useState<string | null>(null);
  const [banModal, setBanModal] = useState<UserRow | null>(null);
  const [banReason, setBanReason] = useState("");
  const [deleteConfirm, setDeleteConfirm] = useState<UserRow | null>(null);

  const supabase = createClient();

  const filtered = users.filter((u) => {
    const matchSearch =
      !search ||
      u.display_name?.toLowerCase().includes(search.toLowerCase()) ||
      u.email.toLowerCase().includes(search.toLowerCase());

    const matchFilter =
      filter === "all" ||
      (filter === "admin" && u.role === "admin") ||
      (filter === "banned" && u.is_banned);

    return matchSearch && matchFilter;
  });

  async function banUser(user: UserRow) {
    setActionLoading(user.id);
    const { error } = await supabase
      .from("profiles")
      .update({ is_banned: true, ban_reason: banReason || "Violated community guidelines" })
      .eq("id", user.id);

    if (!error) {
      setUsers((prev) =>
        prev.map((u) =>
          u.id === user.id ? { ...u, is_banned: true, ban_reason: banReason } : u
        )
      );
    }
    setActionLoading(null);
    setBanModal(null);
    setBanReason("");
  }

  async function unbanUser(userId: string) {
    setActionLoading(userId);
    const { error } = await supabase
      .from("profiles")
      .update({ is_banned: false, ban_reason: null })
      .eq("id", userId);

    if (!error) {
      setUsers((prev) =>
        prev.map((u) => (u.id === userId ? { ...u, is_banned: false, ban_reason: null } : u))
      );
    }
    setActionLoading(null);
  }

  async function toggleAdmin(user: UserRow) {
    const newRole = user.role === "admin" ? "user" : "admin";
    setActionLoading(user.id);
    const { error } = await supabase
      .from("profiles")
      .update({ role: newRole })
      .eq("id", user.id);

    if (!error) {
      setUsers((prev) =>
        prev.map((u) => (u.id === user.id ? { ...u, role: newRole } : u))
      );
    }
    setActionLoading(null);
  }

  async function deleteUser(user: UserRow) {
    setActionLoading(user.id);
    // Delete profile (cascades to all user data via FK constraints)
    const { error } = await supabase.from("profiles").delete().eq("id", user.id);

    if (!error) {
      setUsers((prev) => prev.filter((u) => u.id !== user.id));
    }
    setActionLoading(null);
    setDeleteConfirm(null);
  }

  return (
    <div className="space-y-5">
      {/* Filters */}
      <div className="card flex flex-wrap items-center gap-4">
        <div className="relative flex-1 min-w-[200px]">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
          <input
            type="text"
            placeholder="Search by name or email…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="input pl-9"
          />
        </div>
        <div className="flex gap-2">
          {(["all", "admin", "banned"] as const).map((f) => (
            <button
              key={f}
              onClick={() => setFilter(f)}
              className={cn(
                "px-4 py-2 rounded-lg text-sm font-medium transition-colors capitalize",
                filter === f
                  ? "bg-primary text-white"
                  : "bg-gray-100 text-gray-600 hover:bg-gray-200"
              )}
            >
              {f}
            </button>
          ))}
        </div>
        <span className="text-sm text-gray-400 ml-auto">
          {filtered.length} user{filtered.length !== 1 ? "s" : ""}
        </span>
      </div>

      {/* Desktop table */}
      <div className="card p-0 overflow-hidden hidden md:block">
        {filtered.length === 0 ? (
          <EmptyState icon={UserX} title="No users found" description="Try adjusting your search or filters" />
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="bg-gray-50 border-b border-gray-100">
                <tr className="text-left">
                  <th className="px-6 py-3 font-medium text-gray-500">User</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Email</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Role</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Streak</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Joined</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Status</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Actions</th>
                </tr>
              </thead>
              <tbody>
                {filtered.map((user) => (
                  <tr
                    key={user.id}
                    className="border-b border-gray-50 last:border-0 hover:bg-gray-50/50 transition-colors"
                  >
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3">
                        <div className="w-9 h-9 rounded-full bg-primary/10 flex items-center justify-center flex-shrink-0">
                          <span className="text-primary font-bold text-sm">
                            {(user.display_name ?? "?")[0].toUpperCase()}
                          </span>
                        </div>
                        <p className="font-medium text-gray-900">{user.display_name}</p>
                      </div>
                    </td>
                    <td className="px-6 py-4 text-gray-500">{user.email}</td>
                    <td className="px-6 py-4">
                      <Badge variant={user.role === "admin" ? "purple" : "default"}>
                        {user.role}
                      </Badge>
                    </td>
                    <td className="px-6 py-4">
                      <span className="flex items-center gap-1 text-orange-500 font-medium">
                        🔥 {user.streak ?? 0}
                      </span>
                    </td>
                    <td className="px-6 py-4 text-gray-500">{formatDate(user.created_at)}</td>
                    <td className="px-6 py-4">
                      {user.is_banned ? (
                        <Badge variant="danger">Banned</Badge>
                      ) : (
                        <Badge variant="success">Active</Badge>
                      )}
                    </td>
                    <td className="px-6 py-4">
                      <UserActions
                        user={user}
                        loading={actionLoading === user.id}
                        onBan={() => setBanModal(user)}
                        onUnban={() => unbanUser(user.id)}
                        onToggleAdmin={() => toggleAdmin(user)}
                        onDelete={() => setDeleteConfirm(user)}
                      />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* Mobile / tablet cards */}
      <div className="md:hidden space-y-3">
        {filtered.length === 0 ? (
          <div className="card">
            <EmptyState icon={UserX} title="No users found" description="Try adjusting your search or filters" />
          </div>
        ) : (
          filtered.map((user) => (
            <div key={user.id} className="card space-y-4">
              {/* Header row */}
              <div className="flex items-center justify-between">
                <div className="flex items-center gap-3">
                  <div className="w-10 h-10 rounded-full bg-primary/10 flex items-center justify-center flex-shrink-0">
                    <span className="text-primary font-bold">
                      {(user.display_name ?? "?")[0].toUpperCase()}
                    </span>
                  </div>
                  <div>
                    <p className="font-semibold text-gray-900">{user.display_name}</p>
                    <p className="text-xs text-gray-500">{user.email}</p>
                  </div>
                </div>
                <div className="flex flex-col items-end gap-1">
                  <Badge variant={user.role === "admin" ? "purple" : "default"}>{user.role}</Badge>
                  {user.is_banned ? (
                    <Badge variant="danger">Banned</Badge>
                  ) : (
                    <Badge variant="success">Active</Badge>
                  )}
                </div>
              </div>

              {/* Stats row */}
              <div className="flex items-center gap-4 text-sm text-gray-500 border-t border-gray-50 pt-3">
                <span className="flex items-center gap-1 text-orange-500 font-medium">
                  🔥 {user.streak ?? 0} streak
                </span>
                <span>Joined {formatDate(user.created_at)}</span>
              </div>

              {/* Actions */}
              <div className="flex flex-wrap gap-2 border-t border-gray-50 pt-3">
                <UserActions
                  user={user}
                  loading={actionLoading === user.id}
                  onBan={() => setBanModal(user)}
                  onUnban={() => unbanUser(user.id)}
                  onToggleAdmin={() => toggleAdmin(user)}
                  onDelete={() => setDeleteConfirm(user)}
                />
              </div>
            </div>
          ))
        )}
      </div>

      {/* Ban Modal */}
      {banModal && (
        <Modal>
          <h3 className="text-lg font-bold text-gray-900 mb-1">
            Ban {banModal.display_name}?
          </h3>
          <p className="text-sm text-gray-500 mb-5">
            This will prevent the user from accessing Quizify. You can unban them at any time.
          </p>
          <textarea
            value={banReason}
            onChange={(e) => setBanReason(e.target.value)}
            placeholder="Reason for ban (optional)…"
            className="input resize-none h-24 mb-4"
          />
          <div className="flex gap-3">
            <button onClick={() => setBanModal(null)} className="btn-ghost flex-1">
              Cancel
            </button>
            <button
              onClick={() => banUser(banModal)}
              disabled={actionLoading === banModal.id}
              className="btn-danger flex-1"
            >
              {actionLoading === banModal.id ? "Banning…" : "Confirm Ban"}
            </button>
          </div>
        </Modal>
      )}

      {/* Delete Confirm Modal */}
      {deleteConfirm && (
        <Modal>
          <h3 className="text-lg font-bold text-gray-900 mb-1">
            Delete {deleteConfirm.display_name}?
          </h3>
          <p className="text-sm text-gray-500 mb-5">
            This will permanently delete the account and all their data — materials, study sets,
            and reviews. <span className="font-semibold text-red-600">This cannot be undone.</span>
          </p>
          <div className="flex gap-3">
            <button onClick={() => setDeleteConfirm(null)} className="btn-ghost flex-1">
              Cancel
            </button>
            <button
              onClick={() => deleteUser(deleteConfirm)}
              disabled={actionLoading === deleteConfirm.id}
              className="btn-danger flex-1"
            >
              {actionLoading === deleteConfirm.id ? "Deleting…" : "Delete Permanently"}
            </button>
          </div>
        </Modal>
      )}
    </div>
  );
}

// ── Shared action buttons ─────────────────────────────────────────────────────

function UserActions({
  user,
  loading,
  onBan,
  onUnban,
  onToggleAdmin,
  onDelete,
}: {
  user: UserRow;
  loading: boolean;
  onBan: () => void;
  onUnban: () => void;
  onToggleAdmin: () => void;
  onDelete: () => void;
}) {
  return (
    <>
      {user.is_banned ? (
        <button
          onClick={onUnban}
          disabled={loading}
          className="flex items-center gap-1 text-xs px-3 py-1.5 bg-green-50 text-green-700 rounded-lg hover:bg-green-100 transition-colors disabled:opacity-50"
        >
          <CheckCircle className="w-3.5 h-3.5" />
          Unban
        </button>
      ) : (
        <button
          onClick={onBan}
          disabled={loading}
          className="flex items-center gap-1 text-xs px-3 py-1.5 bg-orange-50 text-orange-700 rounded-lg hover:bg-orange-100 transition-colors disabled:opacity-50"
        >
          <Ban className="w-3.5 h-3.5" />
          Ban
        </button>
      )}
      <button
        onClick={onToggleAdmin}
        disabled={loading}
        className="flex items-center gap-1 text-xs px-3 py-1.5 bg-purple-50 text-purple-700 rounded-lg hover:bg-purple-100 transition-colors disabled:opacity-50"
      >
        <Shield className="w-3.5 h-3.5" />
        {user.role === "admin" ? "Remove Admin" : "Make Admin"}
      </button>
      <button
        onClick={onDelete}
        disabled={loading}
        className="flex items-center gap-1 text-xs px-3 py-1.5 bg-red-50 text-red-700 rounded-lg hover:bg-red-100 transition-colors disabled:opacity-50"
      >
        <Trash2 className="w-3.5 h-3.5" />
        Delete
      </button>
    </>
  );
}

// ── Modal wrapper ─────────────────────────────────────────────────────────────

function Modal({ children }: { children: React.ReactNode }) {
  return (
    <div className="fixed inset-0 bg-black/40 backdrop-blur-sm z-50 flex items-center justify-center p-4">
      <div className="bg-white rounded-2xl shadow-2xl w-full max-w-md p-6">
        {children}
      </div>
    </div>
  );
}
