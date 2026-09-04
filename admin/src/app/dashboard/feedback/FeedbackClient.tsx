"use client";

import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import {
  Search,
  MessageSquare,
  Bug,
  Sparkles,
  Trash2,
  Inbox,
  CircleDot,
  CheckCircle2,
  Clock,
  Ban,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { cn, formatDateTime, timeAgo } from "@/lib/utils";
import type {
  Feedback,
  FeedbackCategory,
  FeedbackStats,
  FeedbackStatus,
} from "@/types/database";

// ── Display maps ─────────────────────────────────────────────────────────────

const CATEGORY_META: Record<
  FeedbackCategory,
  { emoji: string; label: string; variant: "danger" | "warning" | "success" | "purple" | "info" }
> = {
  bug: { emoji: "🐞", label: "Bug", variant: "danger" },
  annoying: { emoji: "🙄", label: "Annoying", variant: "warning" },
  love: { emoji: "😍", label: "Love", variant: "success" },
  wish: { emoji: "🙏", label: "Wish", variant: "purple" },
  general: { emoji: "❓", label: "General", variant: "info" },
};

const STATUS_META: Record<
  FeedbackStatus,
  { label: string; variant: "info" | "warning" | "success" | "default" }
> = {
  new: { label: "New", variant: "info" },
  in_progress: { label: "In progress", variant: "warning" },
  resolved: { label: "Resolved", variant: "success" },
  wont_fix: { label: "Won't fix", variant: "default" },
};

const STATUS_ORDER: FeedbackStatus[] = ["new", "in_progress", "resolved", "wont_fix"];
const CATEGORY_ORDER: FeedbackCategory[] = ["bug", "annoying", "love", "wish", "general"];

interface Props {
  initialFeedback: Feedback[];
  stats: FeedbackStats;
}

export default function FeedbackClient({ initialFeedback, stats }: Props) {
  const router = useRouter();

  const [items, setItems] = useState<Feedback[]>(initialFeedback);
  const [selectedId, setSelectedId] = useState<string | null>(
    initialFeedback[0]?.id ?? null
  );
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState<FeedbackStatus | "all">("all");
  const [categoryFilter, setCategoryFilter] = useState<FeedbackCategory | "all">("all");

  const [note, setNote] = useState("");
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [deleteConfirm, setDeleteConfirm] = useState<Feedback | null>(null);

  // The server component re-fetches on router.refresh(); mirror that into local
  // state so the list and the stat tiles never disagree.
  useEffect(() => {
    setItems(initialFeedback);
  }, [initialFeedback]);

  const selected = useMemo(
    () => items.find((f) => f.id === selectedId) ?? null,
    [items, selectedId]
  );

  // Load the selected row's note into the editor when the selection changes.
  useEffect(() => {
    setNote(selected?.admin_note ?? "");
    setError(null);
  }, [selectedId, selected?.admin_note]);

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return items.filter((f) => {
      const matchStatus = statusFilter === "all" || f.status === statusFilter;
      const matchCategory = categoryFilter === "all" || f.category === categoryFilter;
      const matchSearch =
        !q ||
        f.message.toLowerCase().includes(q) ||
        (f.user_display_name ?? "").toLowerCase().includes(q) ||
        (f.user_email ?? "").toLowerCase().includes(q);
      return matchStatus && matchCategory && matchSearch;
    });
  }, [items, search, statusFilter, categoryFilter]);

  async function patch(id: string, body: Record<string, unknown>) {
    setSaving(true);
    setError(null);
    try {
      const res = await fetch("/api/admin/feedback", {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ id, ...body }),
      });
      const json = await res.json();
      if (!res.ok) throw new Error(json.error ?? "Update failed");

      setItems((prev) =>
        prev.map((f) => (f.id === id ? (json.feedback as Feedback) : f))
      );
      router.refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Update failed");
    } finally {
      setSaving(false);
    }
  }

  async function remove(id: string) {
    setSaving(true);
    setError(null);
    try {
      const res = await fetch(`/api/admin/feedback?id=${encodeURIComponent(id)}`, {
        method: "DELETE",
      });
      const json = await res.json();
      if (!res.ok) throw new Error(json.error ?? "Delete failed");

      setItems((prev) => prev.filter((f) => f.id !== id));
      setSelectedId((prev) => (prev === id ? null : prev));
      setDeleteConfirm(null);
      router.refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Delete failed");
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="space-y-5">
      {/* Header */}
      <div>
        <h1 className="text-2xl font-bold text-gray-900">Feedback</h1>
        <p className="text-sm text-gray-500 mt-1">
          What users are telling you from inside the app.
        </p>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-5 gap-3">
        <StatTile label="Total" value={stats.total} icon={Inbox} />
        <StatTile
          label="Unread"
          value={stats.new_count}
          icon={CircleDot}
          tone={stats.new_count > 0 ? "info" : "default"}
          hint="Status is still New"
        />
        <StatTile
          label="Open bugs"
          value={stats.bugs_open}
          icon={Bug}
          tone={stats.bugs_open > 0 ? "danger" : "default"}
        />
        <StatTile label="Last 7 days" value={stats.last_7_days} icon={Sparkles} tone="purple" />
        <StatTile
          label="Resolved"
          value={stats.resolved}
          icon={CheckCircle2}
          tone="success"
        />
      </div>

      {/* Filters */}
      <div className="card flex flex-wrap items-center gap-3">
        <div className="relative flex-1 min-w-[220px]">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
          <input
            type="text"
            placeholder="Search message, name or email…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="input pl-9"
          />
        </div>

        <div className="flex gap-2 flex-wrap">
          <FilterChip
            active={statusFilter === "all"}
            onClick={() => setStatusFilter("all")}
            label="All status"
          />
          {STATUS_ORDER.map((s) => (
            <FilterChip
              key={s}
              active={statusFilter === s}
              onClick={() => setStatusFilter(s)}
              label={STATUS_META[s].label}
            />
          ))}
        </div>

        <div className="flex gap-2 flex-wrap">
          <FilterChip
            active={categoryFilter === "all"}
            onClick={() => setCategoryFilter("all")}
            label="All types"
          />
          {CATEGORY_ORDER.map((c) => (
            <FilterChip
              key={c}
              active={categoryFilter === c}
              onClick={() => setCategoryFilter(c)}
              label={`${CATEGORY_META[c].emoji} ${CATEGORY_META[c].label}`}
            />
          ))}
        </div>

        <span className="text-sm text-gray-400 ml-auto whitespace-nowrap">
          {filtered.length} item{filtered.length !== 1 ? "s" : ""}
        </span>
      </div>

      {/* Master / detail */}
      <div className="grid grid-cols-1 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.15fr)] gap-5 items-start">
        {/* List */}
        <div className="card p-0 overflow-hidden">
          {filtered.length === 0 ? (
            <EmptyState
              icon={MessageSquare}
              title="No feedback here"
              description="Try a different filter, or wait for the next submission."
            />
          ) : (
            <ul className="divide-y divide-gray-50 max-h-[70vh] overflow-y-auto">
              {filtered.map((f) => {
                const meta = CATEGORY_META[f.category];
                const active = f.id === selectedId;
                return (
                  <li key={f.id}>
                    <button
                      onClick={() => setSelectedId(f.id)}
                      className={cn(
                        "w-full text-left px-5 py-4 transition-colors",
                        active ? "bg-gray-50" : "hover:bg-gray-50/60"
                      )}
                    >
                      <div className="flex items-center gap-2 mb-1.5">
                        <span className="text-base leading-none">{meta.emoji}</span>
                        <span className="text-sm font-semibold text-gray-900 truncate">
                          {f.user_display_name ?? "Deleted account"}
                        </span>
                        {f.status === "new" && (
                          <span className="w-1.5 h-1.5 rounded-full bg-blue-500 flex-shrink-0" />
                        )}
                        <span className="ml-auto text-xs text-gray-400 whitespace-nowrap">
                          {timeAgo(f.created_at)}
                        </span>
                      </div>
                      <p className="text-sm text-gray-600 line-clamp-2">{f.message}</p>
                      <div className="flex items-center gap-2 mt-2">
                        <Badge variant={meta.variant}>{meta.label}</Badge>
                        <Badge variant={STATUS_META[f.status].variant}>
                          {STATUS_META[f.status].label}
                        </Badge>
                      </div>
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </div>

        {/* Detail */}
        <div className="card lg:sticky lg:top-6">
          {!selected ? (
            <EmptyState
              icon={MessageSquare}
              title="Nothing selected"
              description="Pick a submission from the list to read it in full."
            />
          ) : (
            <div className="space-y-5">
              {/* Who */}
              <div className="flex items-start gap-3">
                <div className="w-10 h-10 rounded-xl bg-gray-100 flex items-center justify-center text-lg flex-shrink-0">
                  {CATEGORY_META[selected.category].emoji}
                </div>
                <div className="min-w-0 flex-1">
                  <p className="font-semibold text-gray-900 truncate">
                    {selected.user_display_name ?? "Deleted account"}
                  </p>
                  <p className="text-sm text-gray-500 truncate">
                    {selected.user_email ?? "no email on record"}
                  </p>
                </div>
                <button
                  onClick={() => setDeleteConfirm(selected)}
                  className="text-gray-400 hover:text-red-600 transition-colors p-1"
                  title="Delete this submission"
                >
                  <Trash2 className="w-4 h-4" />
                </button>
              </div>

              {/* Message */}
              <div className="bg-gray-50 rounded-xl p-4">
                <p className="text-sm text-gray-800 whitespace-pre-wrap break-words">
                  {selected.message}
                </p>
              </div>

              {/* Context */}
              <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm">
                <Field label="Sent" value={formatDateTime(selected.created_at)} />
                <Field label="Plan" value={selected.plan_at_submit ?? "—"} />
                <Field label="Platform" value={selected.platform ?? "—"} />
                <Field label="App version" value={selected.app_version ?? "—"} />
                {selected.screen && <Field label="Screen" value={selected.screen} />}
                {selected.contact_email && (
                  <Field label="Wants a reply at" value={selected.contact_email} />
                )}
              </dl>

              {/* Status */}
              <div>
                <p className="text-xs font-semibold text-gray-500 uppercase tracking-wide mb-2">
                  Status
                </p>
                <div className="flex flex-wrap gap-2">
                  {STATUS_ORDER.map((s) => {
                    const Icon =
                      s === "new"
                        ? CircleDot
                        : s === "in_progress"
                        ? Clock
                        : s === "resolved"
                        ? CheckCircle2
                        : Ban;
                    const active = selected.status === s;
                    return (
                      <button
                        key={s}
                        disabled={saving || active}
                        onClick={() => patch(selected.id, { status: s })}
                        className={cn(
                          "flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-sm font-medium transition-colors disabled:opacity-60",
                          active
                            ? "bg-primary text-white"
                            : "bg-gray-100 text-gray-600 hover:bg-gray-200"
                        )}
                      >
                        <Icon className="w-3.5 h-3.5" />
                        {STATUS_META[s].label}
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Internal note — visible to the user in-app under "From the team" */}
              <div>
                <p className="text-xs font-semibold text-gray-500 uppercase tracking-wide mb-2">
                  Reply to the user
                </p>
                <textarea
                  value={note}
                  onChange={(e) => setNote(e.target.value)}
                  placeholder="This shows in the app under “From the team”…"
                  className="input resize-none h-24"
                />
                <div className="flex items-center gap-3 mt-2">
                  <button
                    onClick={() => patch(selected.id, { admin_note: note })}
                    disabled={saving || note === (selected.admin_note ?? "")}
                    className="bg-primary text-white px-4 py-2 rounded-lg text-sm font-medium hover:opacity-90 transition-opacity disabled:opacity-50"
                  >
                    {saving ? "Saving…" : "Save reply"}
                  </button>
                  {selected.handled_at && (
                    <span className="text-xs text-gray-400">
                      Last touched {timeAgo(selected.handled_at)}
                    </span>
                  )}
                </div>
              </div>

              {error && <p className="text-sm text-red-600">{error}</p>}
            </div>
          )}
        </div>
      </div>

      {/* Delete confirm */}
      {deleteConfirm && (
        <div className="fixed inset-0 bg-black/40 backdrop-blur-sm z-50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl shadow-2xl w-full max-w-md p-6">
            <h3 className="text-lg font-bold text-gray-900 mb-1">Delete this feedback?</h3>
            <p className="text-sm text-gray-500 mb-5">
              This permanently removes the submission from{" "}
              <span className="font-medium">
                {deleteConfirm.user_display_name ?? "a deleted account"}
              </span>
              . This cannot be undone.
            </p>
            <div className="flex gap-3">
              <button onClick={() => setDeleteConfirm(null)} className="btn-ghost flex-1">
                Cancel
              </button>
              <button
                onClick={() => remove(deleteConfirm.id)}
                disabled={saving}
                className="btn-danger flex-1"
              >
                {saving ? "Deleting…" : "Delete Permanently"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

// ── Small pieces ─────────────────────────────────────────────────────────────

function FilterChip({
  active,
  onClick,
  label,
}: {
  active: boolean;
  onClick: () => void;
  label: string;
}) {
  return (
    <button
      onClick={onClick}
      className={cn(
        "px-3 py-1.5 rounded-lg text-sm font-medium transition-colors whitespace-nowrap",
        active ? "bg-primary text-white" : "bg-gray-100 text-gray-600 hover:bg-gray-200"
      )}
    >
      {label}
    </button>
  );
}

function Field({ label, value }: { label: string; value: string }) {
  return (
    <div className="min-w-0">
      <dt className="text-xs text-gray-400">{label}</dt>
      <dd className="text-gray-700 truncate">{value}</dd>
    </div>
  );
}
