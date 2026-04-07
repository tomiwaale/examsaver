"use client";

import { useState } from "react";
import {
  Search,
  Flag,
  Trash2,
  CheckCircle,
  FileText,
  Filter,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import { formatDate, cn } from "@/lib/utils";
import { createClient } from "@/lib/supabase/client";
import type { Material } from "@/types/database";

type Row = Material & {
  profiles?: { display_name: string; avatar_url: string | null } | null;
};

interface Props {
  initialMaterials: Row[];
}

const STATUS_OPTIONS = ["all", "ready", "processing", "flagged", "error"] as const;
type StatusFilter = (typeof STATUS_OPTIONS)[number];

export default function ModerationTable({ initialMaterials }: Props) {
  const [materials, setMaterials] = useState<Row[]>(initialMaterials);
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState<StatusFilter>("all");
  const [actionLoading, setActionLoading] = useState<string | null>(null);
  const [flagModal, setFlagModal] = useState<Row | null>(null);
  const [flagReason, setFlagReason] = useState("");
  const [deleteConfirm, setDeleteConfirm] = useState<Row | null>(null);

  const supabase = createClient();

  const filtered = materials.filter((m) => {
    const matchSearch =
      !search ||
      m.title?.toLowerCase().includes(search.toLowerCase()) ||
      m.file_name?.toLowerCase().includes(search.toLowerCase()) ||
      m.profiles?.display_name?.toLowerCase().includes(search.toLowerCase());

    const matchStatus =
      statusFilter === "all" || m.status === statusFilter;

    return matchSearch && matchStatus;
  });

  async function flagMaterial(m: Row) {
    setActionLoading(m.id);
    const { error } = await supabase
      .from("materials")
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      .update({
        status: "flagged",
        flagged_reason: flagReason || "Flagged by admin",
      } as never)
      .eq("id", m.id);

    if (!error) {
      setMaterials((prev) =>
        prev.map((r) =>
          r.id === m.id
            ? { ...r, status: "flagged" as const, flagged_reason: flagReason }
            : r
        )
      );
    }
    setActionLoading(null);
    setFlagModal(null);
    setFlagReason("");
  }

  async function approveMaterial(id: string) {
    setActionLoading(id);
    const { error } = await supabase
      .from("materials")
      .update({ status: "ready", flagged_reason: null } as never)
      .eq("id", id);

    if (!error) {
      setMaterials((prev) =>
        prev.map((r) =>
          r.id === id ? { ...r, status: "ready" as const, flagged_reason: null } : r
        )
      );
    }
    setActionLoading(null);
  }

  async function deleteMaterial(id: string) {
    setActionLoading(id);
    const { error } = await supabase.from("materials").delete().eq("id", id);
    if (!error) {
      setMaterials((prev) => prev.filter((r) => r.id !== id));
    }
    setActionLoading(null);
    setDeleteConfirm(null);
  }

  const statusVariant: Record<string, "success" | "warning" | "danger" | "info" | "default"> = {
    ready: "success",
    processing: "warning",
    flagged: "danger",
    error: "danger",
  };

  return (
    <div className="space-y-5">
      {/* Filters */}
      <div className="card flex flex-wrap items-center gap-4">
        <div className="relative flex-1 min-w-[200px]">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
          <input
            type="text"
            placeholder="Search documents or users…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="input pl-9"
          />
        </div>
        <div className="flex gap-2 flex-wrap">
          {STATUS_OPTIONS.map((s) => (
            <button
              key={s}
              onClick={() => setStatusFilter(s)}
              className={cn(
                "px-3 py-1.5 rounded-lg text-sm font-medium transition-colors capitalize",
                statusFilter === s
                  ? "bg-primary text-white"
                  : "bg-gray-100 text-gray-600 hover:bg-gray-200"
              )}
            >
              {s}
            </button>
          ))}
        </div>
        <span className="text-sm text-gray-400 ml-auto">
          {filtered.length} document{filtered.length !== 1 ? "s" : ""}
        </span>
      </div>

      {/* Table */}
      <div className="card p-0 overflow-hidden">
        {filtered.length === 0 ? (
          <EmptyState
            icon={FileText}
            title="No documents found"
            description="Try adjusting your search or status filter"
          />
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="bg-gray-50 border-b border-gray-100">
                <tr className="text-left">
                  <th className="px-6 py-3 font-medium text-gray-500">Document</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Uploaded by</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Size</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Status</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Date</th>
                  <th className="px-6 py-3 font-medium text-gray-500">Actions</th>
                </tr>
              </thead>
              <tbody>
                {filtered.map((m) => (
                  <tr
                    key={m.id}
                    className="border-b border-gray-50 last:border-0 hover:bg-gray-50/50 transition-colors"
                  >
                    <td className="px-6 py-4">
                      <div>
                        <p className="font-medium text-gray-900 truncate max-w-[240px]">
                          {m.title ?? m.file_name}
                        </p>
                        <p className="text-xs text-gray-400">{m.file_name}</p>
                        {m.flagged_reason && (
                          <p className="text-xs text-red-500 mt-0.5">
                            ⚑ {m.flagged_reason}
                          </p>
                        )}
                      </div>
                    </td>
                    <td className="px-6 py-4 text-gray-500">
                      {m.profiles?.display_name ?? "—"}
                    </td>
                    <td className="px-6 py-4 text-gray-500">—</td>
                    <td className="px-6 py-4">
                      <Badge variant={statusVariant[m.status] ?? "default"}>
                        {m.status}
                      </Badge>
                    </td>
                    <td className="px-6 py-4 text-gray-500">
                      {formatDate(m.created_at)}
                    </td>
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-2">
                        {m.status === "flagged" ? (
                          <button
                            onClick={() => approveMaterial(m.id)}
                            disabled={actionLoading === m.id}
                            className="flex items-center gap-1 text-xs px-3 py-1.5 bg-green-50 text-green-700 rounded-lg hover:bg-green-100 transition-colors disabled:opacity-50"
                          >
                            <CheckCircle className="w-3.5 h-3.5" />
                            Approve
                          </button>
                        ) : (
                          <button
                            onClick={() => setFlagModal(m)}
                            disabled={actionLoading === m.id}
                            className="flex items-center gap-1 text-xs px-3 py-1.5 bg-orange-50 text-orange-700 rounded-lg hover:bg-orange-100 transition-colors disabled:opacity-50"
                          >
                            <Flag className="w-3.5 h-3.5" />
                            Flag
                          </button>
                        )}
                        <button
                          onClick={() => setDeleteConfirm(m)}
                          disabled={actionLoading === m.id}
                          className="flex items-center gap-1 text-xs px-3 py-1.5 bg-red-50 text-red-700 rounded-lg hover:bg-red-100 transition-colors disabled:opacity-50"
                        >
                          <Trash2 className="w-3.5 h-3.5" />
                          Delete
                        </button>
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* Flag Modal */}
      {flagModal && (
        <div className="fixed inset-0 bg-black/40 backdrop-blur-sm z-50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl shadow-2xl w-full max-w-md p-6">
            <h3 className="text-lg font-bold text-gray-900 mb-1">
              Flag this document?
            </h3>
            <p className="text-sm text-gray-500 mb-1">
              <span className="font-medium">{flagModal.title ?? flagModal.file_name}</span>
            </p>
            <p className="text-sm text-gray-500 mb-5">
              The document will be hidden from the user&apos;s view pending review.
            </p>
            <textarea
              value={flagReason}
              onChange={(e) => setFlagReason(e.target.value)}
              placeholder="Reason for flagging (optional)…"
              className="input resize-none h-24 mb-4"
            />
            <div className="flex gap-3">
              <button onClick={() => setFlagModal(null)} className="btn-ghost flex-1">
                Cancel
              </button>
              <button
                onClick={() => flagMaterial(flagModal)}
                disabled={actionLoading === flagModal.id}
                className="flex-1 bg-orange-500 text-white px-4 py-2 rounded-lg font-medium hover:bg-orange-600 transition-colors disabled:opacity-50"
              >
                {actionLoading === flagModal.id ? "Flagging…" : "Confirm Flag"}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Delete Confirm Modal */}
      {deleteConfirm && (
        <div className="fixed inset-0 bg-black/40 backdrop-blur-sm z-50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl shadow-2xl w-full max-w-md p-6">
            <h3 className="text-lg font-bold text-gray-900 mb-1">
              Permanently delete?
            </h3>
            <p className="text-sm text-gray-500 mb-5">
              This will permanently delete{" "}
              <span className="font-medium">
                {deleteConfirm.title ?? deleteConfirm.file_name}
              </span>{" "}
              and all its study sets. This cannot be undone.
            </p>
            <div className="flex gap-3">
              <button
                onClick={() => setDeleteConfirm(null)}
                className="btn-ghost flex-1"
              >
                Cancel
              </button>
              <button
                onClick={() => deleteMaterial(deleteConfirm.id)}
                disabled={actionLoading === deleteConfirm.id}
                className="btn-danger flex-1"
              >
                {actionLoading === deleteConfirm.id ? "Deleting…" : "Delete Permanently"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
