"use client";

import { useState } from "react";
import { Search, Ban, CheckCircle, Shield, UserX, Trash2, CreditCard, Download } from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import { formatDate, cn } from "@/lib/utils";
import { createClient } from "@/lib/supabase/client";
import type { PlanTier, PlanStatus, Profile } from "@/types/database";

type UserRow = Profile & {
  email: string;
  streak: number;
  xp: number;
  last_seen_at: string | null;
  has_engaged: boolean | null;
};

interface Props {
  initialUsers: UserRow[];
}

const PLAN_META: Record<PlanTier, { label: string; variant: "default" | "info" | "purple" | "success" | "danger" }> = {
  free:     { label: "Free",     variant: "default" },
  standard: { label: "Standard", variant: "info" },
  premium:  { label: "Premium",  variant: "purple" },
};

const STATUS_META: Record<PlanStatus, { label: string; variant: "default" | "info" | "purple" | "success" | "danger" }> = {
  active:   { label: "Active",   variant: "success" },
  trialing: { label: "Trial",    variant: "info" },
  past_due: { label: "Past Due", variant: "danger" },
  cancelled:{ label: "Cancelled",variant: "default" },
  expired:  { label: "Expired",  variant: "danger" },
};

export default function UsersTable({ initialUsers }: Props) {
  const [users, setUsers] = useState<UserRow[]>(initialUsers);
  const [search, setSearch] = useState("");
  const [filter, setFilter] = useState<"all" | "admin" | "banned" | "inactive" | "never_engaged" | "reengagement">("all");
  const [inactiveDays, setInactiveDays] = useState("14");
  const [actionLoading, setActionLoading] = useState<string | null>(null);
  const [banModal, setBanModal] = useState<UserRow | null>(null);
  const [banReason, setBanReason] = useState("");
  const [deleteConfirm, setDeleteConfirm] = useState<UserRow | null>(null);
  const [deleteError, setDeleteError] = useState<string | null>(null);
  const [planModal, setPlanModal] = useState<UserRow | null>(null);

  const supabase = createClient();

  const inactivityDays = Math.min(3650, Math.max(1, Number.parseInt(inactiveDays, 10) || 14));
  const inactivityCutoff = Date.now() - inactivityDays * 24 * 60 * 60 * 1000;

  function isInactive(user: UserRow) {
    return new Date(user.last_seen_at ?? user.created_at).getTime() < inactivityCutoff;
  }

  function isNeverEngaged(user: UserRow) {
    return user.has_engaged === false && new Date(user.created_at).getTime() < inactivityCutoff;
  }

  const filtered = users.filter((u) => {
    const matchSearch =
      !search ||
      u.display_name?.toLowerCase().includes(search.toLowerCase()) ||
      u.email.toLowerCase().includes(search.toLowerCase()) ||
      (u.phone ?? "").toLowerCase().includes(search.toLowerCase());

    const matchFilter =
      filter === "all" ||
      (filter === "admin" && u.role === "admin") ||
      (filter === "banned" && u.is_banned) ||
      (filter === "inactive" && isInactive(u)) ||
      (filter === "never_engaged" && isNeverEngaged(u)) ||
      (filter === "reengagement" && (isInactive(u) || isNeverEngaged(u)));

    return matchSearch && matchFilter;
  });

  async function banUser(user: UserRow) {
    setActionLoading(user.id);
    const { error } = await supabase
      .from("profiles")
      .update({ is_banned: true, ban_reason: banReason || "Violated community guidelines" } as never)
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
      .update({ is_banned: false, ban_reason: null } as never)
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
      .update({ role: newRole } as never)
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
    setDeleteError(null);

    // Must go through the server: RLS denies DELETE on profiles, and the auth
    // account only goes away via the service-role Auth admin API.
    const res = await fetch(`/api/admin/users/${user.id}`, { method: "DELETE" });

    if (res.ok) {
      setUsers((prev) => prev.filter((u) => u.id !== user.id));
      setDeleteConfirm(null);
    } else {
      const data = await res.json().catch(() => ({}));
      setDeleteError(data.error ?? "Failed to delete account. Please try again.");
    }
    setActionLoading(null);
  }

  async function changePlan(
    user: UserRow,
    plan: PlanTier,
    billing_cycle: "monthly" | "yearly",
    note: string
  ) {
    setActionLoading(user.id);
    const res = await fetch(`/api/admin/users/${user.id}/plan`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ plan, billing_cycle, note: note || undefined }),
    });

    if (res.ok) {
      const data = await res.json();
      setUsers((prev) =>
        prev.map((u) =>
          u.id === user.id
            ? {
                ...u,
                plan: data.plan as PlanTier,
                plan_status: "active" as PlanStatus,
                current_period_end: data.period_end ?? null,
              }
            : u
        )
      );
    }
    setActionLoading(null);
    setPlanModal(null);
  }

  function exportCsv() {
    const columns: { key: keyof UserRow; label: string }[] = [
      { key: "display_name", label: "Name" },
      { key: "email", label: "Email" },
      { key: "phone", label: "Phone" },
      { key: "role", label: "Role" },
      { key: "plan", label: "Plan" },
      { key: "plan_status", label: "Plan Status" },
      { key: "current_period_end", label: "Plan Ends" },
      { key: "streak", label: "Streak" },
      { key: "xp", label: "XP" },
      { key: "is_banned", label: "Banned" },
      { key: "created_at", label: "Joined" },
      { key: "id", label: "User ID" },
    ];

    const escape = (val: unknown) => {
      const s = val === null || val === undefined ? "" : String(val);
      return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
    };

    const header = columns.map((c) => c.label).join(",");
    const rows = filtered.map((u) =>
      columns.map((c) => escape(u[c.key])).join(",")
    );
    const csv = [header, ...rows].join("\n");

    const blob = new Blob([`﻿${csv}`], { type: "text/csv;charset=utf-8;" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `examsaver-users-${new Date().toISOString().slice(0, 10)}.csv`;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    URL.revokeObjectURL(url);
  }

  return (
    <div className="space-y-5">
      {/* Filters */}
      <div className="card flex flex-wrap items-center gap-4">
        <div className="relative flex-1 min-w-[200px]">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
          <input
            type="text"
            placeholder="Search by name, email or phone…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="input pl-9"
          />
        </div>
        <div className="flex flex-wrap gap-2">
          {(["all", "reengagement", "inactive", "never_engaged", "admin", "banned"] as const).map((f) => (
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
              {f === "never_engaged" ? "Never engaged" : f === "reengagement" ? "Re-engagement" : f}
            </button>
          ))}
        </div>
        {(filter === "inactive" || filter === "never_engaged" || filter === "reengagement") && (
          <label className="flex items-center gap-2 text-sm text-gray-600 whitespace-nowrap">
            Days
            <input
              type="number"
              min="1"
              max="3650"
              value={inactiveDays}
              onChange={(event) => setInactiveDays(event.target.value)}
              className="input w-20 py-1.5"
              aria-label="Inactivity days"
            />
          </label>
        )}
        <button
          onClick={exportCsv}
          disabled={filtered.length === 0}
          className="flex items-center gap-2 px-4 py-2 rounded-lg text-sm font-medium bg-primary text-white hover:bg-primary/90 transition-colors disabled:opacity-50"
        >
          <Download className="w-4 h-4" />
          Export CSV
        </button>
        <span className="text-sm text-gray-400">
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
                  <th className="px-6 py-3 font-medium text-gray-500">Phone</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Role</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Plan</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Streak</th>
                  <th className="px-6 py-3 font-medium text-gray-500">XP</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Joined</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Last Active</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Engagement</th>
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
                    <td className="px-6 py-4 text-gray-500">
                      {user.phone ? (
                        <a href={`tel:${user.phone}`} className="hover:text-primary">
                          {user.phone}
                        </a>
                      ) : (
                        <span className="text-gray-300">—</span>
                      )}
                    </td>
                    <td className="px-6 py-4">
                      <Badge variant={user.role === "admin" ? "purple" : "default"}>
                        {user.role}
                      </Badge>
                    </td>
                    <td className="px-6 py-4">
                      <PlanBadge plan={user.plan ?? "free"} status={user.plan_status ?? "active"} />
                    </td>
                    <td className="px-6 py-4">
                      <span className="flex items-center gap-1 text-orange-500 font-medium">
                        🔥 {user.streak ?? 0}
                      </span>
                    </td>
                    <td className="px-6 py-4">
                      <span className="flex items-center gap-1 text-yellow-600 font-medium">
                        ⭐ {user.xp ?? 0}
                      </span>
                    </td>
                    <td className="px-6 py-4 text-gray-500">{formatDate(user.created_at)}</td>
                    <td className="px-6 py-4 text-gray-500">
                      {user.last_seen_at ? formatDate(user.last_seen_at) : <span className="text-gray-300">Never opened</span>}
                    </td>
                    <td className="px-6 py-4">
                      <Badge variant={user.has_engaged === true ? "success" : user.has_engaged === false ? "warning" : "default"}>
                        {user.has_engaged === true ? "Engaged" : user.has_engaged === false ? "No activity" : "Not tracked"}
                      </Badge>
                    </td>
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
                        onDelete={() => {
                    setDeleteError(null);
                    setDeleteConfirm(user);
                  }}
                        onChangePlan={() => setPlanModal(user)}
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
                    {user.phone && (
                      <a href={`tel:${user.phone}`} className="text-xs text-gray-500 hover:text-primary">
                        {user.phone}
                      </a>
                    )}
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
                <span className="flex items-center gap-1 text-yellow-600 font-medium">
                  ⭐ {user.xp ?? 0} XP
                </span>
                <span>Joined {formatDate(user.created_at)}</span>
                <PlanBadge plan={user.plan ?? "free"} status={user.plan_status ?? "active"} />
                <span>{user.last_seen_at ? `Active ${formatDate(user.last_seen_at)}` : "Never opened"}</span>
                {user.has_engaged === false && <Badge variant="warning">No activity</Badge>}
              </div>

              {/* Actions */}
              <div className="flex flex-wrap gap-2 border-t border-gray-50 pt-3">
                <UserActions
                  user={user}
                  loading={actionLoading === user.id}
                  onBan={() => setBanModal(user)}
                  onUnban={() => unbanUser(user.id)}
                  onToggleAdmin={() => toggleAdmin(user)}
                  onDelete={() => {
                    setDeleteError(null);
                    setDeleteConfirm(user);
                  }}
                  onChangePlan={() => setPlanModal(user)}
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
            This will prevent the user from accessing ExamSaver. You can unban them at any time.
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
          {deleteError && (
            <p className="text-sm text-red-600 bg-red-50 border border-red-100 rounded-lg px-3 py-2 mb-4">
              {deleteError}
            </p>
          )}
          <div className="flex gap-3">
            <button
              onClick={() => {
                setDeleteConfirm(null);
                setDeleteError(null);
              }}
              className="btn-ghost flex-1"
            >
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

      {/* Change Plan Modal */}
      {planModal && (
        <ChangePlanModal
          user={planModal}
          loading={actionLoading === planModal.id}
          onClose={() => setPlanModal(null)}
          onConfirm={(plan, cycle, note) => changePlan(planModal, plan, cycle, note)}
        />
      )}
    </div>
  );
}

// ── Plan badge ────────────────────────────────────────────────────────────────

function PlanBadge({ plan, status }: { plan: PlanTier; status: PlanStatus }) {
  const p = PLAN_META[plan] ?? PLAN_META.free;
  const s = STATUS_META[status] ?? STATUS_META.active;
  return (
    <div className="flex flex-col gap-0.5">
      <Badge variant={p.variant}>{p.label}</Badge>
      {status !== "active" && <Badge variant={s.variant}>{s.label}</Badge>}
    </div>
  );
}

// ── Change Plan Modal ─────────────────────────────────────────────────────────

function ChangePlanModal({
  user,
  loading,
  onClose,
  onConfirm,
}: {
  user: UserRow;
  loading: boolean;
  onClose: () => void;
  onConfirm: (plan: PlanTier, cycle: "monthly" | "yearly", note: string) => void;
}) {
  const [plan, setPlan] = useState<PlanTier>(user.plan ?? "free");
  const [cycle, setCycle] = useState<"monthly" | "yearly">("monthly");
  const [note, setNote] = useState("");

  const isPaid = plan !== "free";

  return (
    <Modal>
      <div className="flex items-center gap-3 mb-4">
        <div className="w-10 h-10 rounded-full bg-primary/10 flex items-center justify-center flex-shrink-0">
          <CreditCard className="w-5 h-5 text-primary" />
        </div>
        <div>
          <h3 className="text-lg font-bold text-gray-900">Change Plan</h3>
          <p className="text-sm text-gray-500">{user.display_name} · {user.email}</p>
        </div>
      </div>

      {/* Current plan */}
      <div className="bg-gray-50 rounded-xl px-4 py-3 mb-5 flex items-center justify-between">
        <span className="text-sm text-gray-500">Current plan</span>
        <PlanBadge plan={user.plan ?? "free"} status={user.plan_status ?? "active"} />
      </div>

      {/* Plan selector */}
      <label className="block text-sm font-medium text-gray-700 mb-2">New plan</label>
      <div className="grid grid-cols-3 gap-2 mb-4">
        {(["free", "standard", "premium"] as PlanTier[]).map((p) => (
          <button
            key={p}
            onClick={() => setPlan(p)}
            className={cn(
              "py-2.5 rounded-xl text-sm font-semibold border-2 transition-all capitalize",
              plan === p
                ? "border-primary bg-primary/5 text-primary"
                : "border-gray-200 text-gray-600 hover:border-gray-300"
            )}
          >
            {p}
          </button>
        ))}
      </div>

      {/* Billing cycle — only for paid plans */}
      {isPaid && (
        <>
          <label className="block text-sm font-medium text-gray-700 mb-2">Billing cycle</label>
          <div className="grid grid-cols-2 gap-2 mb-4">
            {(["monthly", "yearly"] as const).map((c) => (
              <button
                key={c}
                onClick={() => setCycle(c)}
                className={cn(
                  "py-2.5 rounded-xl text-sm font-semibold border-2 transition-all capitalize",
                  cycle === c
                    ? "border-primary bg-primary/5 text-primary"
                    : "border-gray-200 text-gray-600 hover:border-gray-300"
                )}
              >
                {c === "monthly" ? "Monthly" : "Yearly"}
              </button>
            ))}
          </div>
        </>
      )}

      {/* Note */}
      <label className="block text-sm font-medium text-gray-700 mb-2">Note (optional)</label>
      <textarea
        value={note}
        onChange={(e) => setNote(e.target.value)}
        placeholder="Reason for manual plan change…"
        className="input resize-none h-20 mb-5"
      />

      {/* Info */}
      <p className="text-xs text-gray-400 mb-5">
        {plan === "free"
          ? "Access will revert to Free limits immediately."
          : `Access period: ${cycle === "yearly" ? "365 days" : "31 days"} from now.`}
        {" "}No payment is processed — this is a manual override.
      </p>

      <div className="flex gap-3">
        <button onClick={onClose} className="btn-ghost flex-1" disabled={loading}>
          Cancel
        </button>
        <button
          onClick={() => onConfirm(plan, isPaid ? cycle : "monthly", note)}
          disabled={loading || plan === (user.plan ?? "free")}
          className="flex-1 py-2.5 rounded-xl bg-primary text-white text-sm font-semibold hover:bg-primary/90 transition-colors disabled:opacity-50"
        >
          {loading ? "Updating…" : "Confirm Change"}
        </button>
      </div>
    </Modal>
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
  onChangePlan,
}: {
  user: UserRow;
  loading: boolean;
  onBan: () => void;
  onUnban: () => void;
  onToggleAdmin: () => void;
  onDelete: () => void;
  onChangePlan: () => void;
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
        onClick={onChangePlan}
        disabled={loading}
        className="flex items-center gap-1 text-xs px-3 py-1.5 bg-blue-50 text-blue-700 rounded-lg hover:bg-blue-100 transition-colors disabled:opacity-50"
      >
        <CreditCard className="w-3.5 h-3.5" />
        Plan
      </button>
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
