"use client";

import { useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import {
  AlertTriangle, CheckCircle2, Clock, Loader2, Mail, MailCheck, Search,
  Trash2, Upload, UserPlus, Users, XCircle,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import StatTile from "@/components/ui/StatTile";
import { cn } from "@/lib/utils";
import type {
  CompetitionRosterEntry, CompetitionResultRow, ParticipantStatus,
} from "@/types/database";

const SAMPLE = `email,name,matric no
ada.obi@unical.edu.ng,Ada Obi,CSC/2021/041
tunde.bello@unical.edu.ng,Tunde Bello,CSC/2021/042`;

const STATUS_BADGE: Record<
  ParticipantStatus,
  { label: string; variant: "success" | "info" | "warning" | "default" }
> = {
  submitted: { label: "Submitted", variant: "success" },
  in_progress: { label: "In progress", variant: "info" },
  joined: { label: "Joined", variant: "warning" },
  no_show: { label: "Not joined", variant: "default" },
};

interface UploadOutcome {
  added: number;
  already_present: number;
  duplicates_in_upload: number;
  skipped: { line: number; value: string; reason: string }[];
  roster_size: number;
}

interface Props {
  orgId: string;
  compId: string;
  canEdit: boolean;
  competitionStatus: string;
  inviteCode: string | null;
  initialRoster: CompetitionRosterEntry[];
  results: CompetitionResultRow[];
}

export default function RosterClient({
  orgId, compId, canEdit, competitionStatus, inviteCode, initialRoster, results,
}: Props) {
  const router = useRouter();
  const fileRef = useRef<HTMLInputElement>(null);

  const [roster, setRoster] = useState(initialRoster);
  const [pasted, setPasted] = useState("");
  const [uploading, setUploading] = useState(false);
  const [inviting, setInviting] = useState(false);
  const [outcome, setOutcome] = useState<UploadOutcome | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [search, setSearch] = useState("");
  const [showAdd, setShowAdd] = useState(initialRoster.length === 0);

  // Roster entries carry the invite state; the results rows carry what each
  // person actually did. Join them by email so one table answers "did the
  // people I invited turn up".
  const statusByEmail = useMemo(() => {
    const map = new Map<string, CompetitionResultRow>();
    for (const row of results) {
      if (row.email) map.set(row.email.toLowerCase(), row);
    }
    return map;
  }, [results]);

  const filtered = useMemo(() => {
    const term = search.trim().toLowerCase();
    if (!term) return roster;
    return roster.filter((entry) =>
      [entry.email, entry.full_name, entry.external_id]
        .some((value) => value?.toLowerCase().includes(term))
    );
  }, [roster, search]);

  const uninvited = roster.filter((entry) => !entry.invited_at).length;
  const joined = roster.filter((entry) => {
    const status = statusByEmail.get(entry.email)?.status;
    return status && status !== "no_show";
  }).length;
  const submitted = roster.filter(
    (entry) => statusByEmail.get(entry.email)?.status === "submitted",
  ).length;

  async function reloadRoster() {
    const res = await fetch(`/api/org/${orgId}/competitions/${compId}/roster`, {
      cache: "no-store",
    });
    if (res.ok) setRoster(await res.json());
    router.refresh();
  }

  async function submitCsv(csv: string) {
    if (!csv.trim()) {
      setError("Paste a list or choose a file first.");
      return;
    }
    setUploading(true);
    setError(null);
    setMessage(null);
    setOutcome(null);
    try {
      const res = await fetch(`/api/org/${orgId}/competitions/${compId}/roster`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ csv }),
      });
      const payload = await res.json();
      if (!res.ok) throw new Error(payload.error ?? "Could not add those entries");

      setOutcome(payload as UploadOutcome);
      setPasted("");
      if (fileRef.current) fileRef.current.value = "";
      await reloadRoster();
      setShowAdd(false);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not add those entries");
    } finally {
      setUploading(false);
    }
  }

  async function handleFile(file: File | null) {
    if (!file) return;
    const text = await file.text();
    await submitCsv(text);
  }

  async function removeEntry(entryId: string) {
    setError(null);
    const previous = roster;
    setRoster((list) => list.filter((entry) => entry.id !== entryId));
    const res = await fetch(
      `/api/org/${orgId}/competitions/${compId}/roster?entryId=${entryId}`,
      { method: "DELETE" },
    );
    if (!res.ok) {
      setRoster(previous);
      setError("Could not remove that entry.");
    }
  }

  async function sendInvites() {
    setInviting(true);
    setError(null);
    setMessage(null);
    try {
      const res = await fetch(
        `/api/org/${orgId}/competitions/${compId}/roster/invite`,
        { method: "POST" },
      );
      const payload = await res.json();
      if (!res.ok) throw new Error(payload.error ?? "Could not send invites");
      setMessage(
        `Inviting ${payload.queued} student${payload.queued === 1 ? "" : "s"} — emails go out in the background, and each one is marked invited only once it lands.`,
      );
      // The stamps land asynchronously; give the send a moment before reloading.
      setTimeout(reloadRoster, 4000);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not send invites");
    } finally {
      setInviting(false);
    }
  }

  return (
    <div className="space-y-5">
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
        <StatTile label="On the roster" value={roster.length} hint="pre-registered" icon={Users} tone="info" />
        <StatTile label="Invited" value={roster.length - uninvited}
          hint={uninvited > 0 ? `${uninvited} not yet invited` : "everyone invited"}
          icon={MailCheck} tone="purple" />
        <StatTile label="Turned up" value={joined}
          hint={roster.length > 0 ? `${Math.round((joined / roster.length) * 100)}% of the list` : "—"}
          icon={CheckCircle2} tone="success" />
        <StatTile label="Never showed" value={roster.length - joined}
          hint="invited but never joined" icon={XCircle} tone="danger" />
      </div>

      {message && (
        <div className="card p-3 flex items-start gap-2 border-l-4 border-l-success">
          <CheckCircle2 className="w-4 h-4 text-success flex-shrink-0 mt-0.5" />
          <p className="text-sm text-gray-700">{message}</p>
        </div>
      )}
      {error && (
        <div className="card p-3 flex items-start gap-2 border-l-4 border-l-danger">
          <AlertTriangle className="w-4 h-4 text-danger flex-shrink-0 mt-0.5" />
          <p className="text-sm text-gray-700">{error}</p>
        </div>
      )}

      {outcome && (
        <div className="card p-4 space-y-2 border-l-4 border-l-primary">
          <p className="text-sm font-semibold text-gray-900">
            Added {outcome.added} student{outcome.added === 1 ? "" : "s"} — roster is now {outcome.roster_size}.
          </p>
          <div className="text-xs text-gray-500 space-y-0.5">
            {outcome.already_present > 0 && (
              <p>{outcome.already_present} were already on the roster and were left as they are.</p>
            )}
            {outcome.duplicates_in_upload > 0 && (
              <p>{outcome.duplicates_in_upload} duplicate row{outcome.duplicates_in_upload === 1 ? "" : "s"} in the upload {outcome.duplicates_in_upload === 1 ? "was" : "were"} merged.</p>
            )}
            {outcome.skipped.length > 0 && (
              <div className="pt-1">
                <p className="text-danger font-medium">
                  {outcome.skipped.length} row{outcome.skipped.length === 1 ? "" : "s"} skipped:
                </p>
                <ul className="mt-0.5 space-y-0.5">
                  {outcome.skipped.slice(0, 5).map((row) => (
                    <li key={row.line} className="font-mono text-[11px] text-gray-400">
                      line {row.line}: {row.value.slice(0, 60)} — {row.reason}
                    </li>
                  ))}
                  {outcome.skipped.length > 5 && <li>…and {outcome.skipped.length - 5} more</li>}
                </ul>
              </div>
            )}
          </div>
        </div>
      )}

      {/* Add students */}
      {canEdit && (
        <div className="card p-5">
          <div className="flex items-center justify-between gap-3">
            <div>
              <h2 className="text-sm font-bold text-gray-900">Add students</h2>
              <p className="text-xs text-gray-500 mt-0.5">
                Upload a CSV or paste a list. Headers optional — one email per line works too.
              </p>
            </div>
            <button
              onClick={() => setShowAdd((v) => !v)}
              className="inline-flex items-center gap-2 border border-gray-200 text-gray-700 px-3 py-1.5 rounded-xl text-xs font-medium hover:bg-gray-50 transition-colors flex-shrink-0"
            >
              <UserPlus className="w-3.5 h-3.5" />
              {showAdd ? "Hide" : "Add"}
            </button>
          </div>

          {showAdd && (
            <div className="mt-4 space-y-3">
              <div>
                <label className="block text-xs font-medium text-gray-500 mb-1">CSV file</label>
                <input
                  ref={fileRef}
                  type="file"
                  accept=".csv,.txt,text/csv,text/plain"
                  disabled={uploading}
                  onChange={(e) => handleFile(e.target.files?.[0] ?? null)}
                  className="w-full text-sm border border-gray-200 rounded-xl px-3 py-2 file:mr-3 file:py-1 file:px-3 file:rounded-lg file:border-0 file:bg-primary/10 file:text-primary file:text-xs file:font-medium"
                />
              </div>

              <div>
                <label className="block text-xs font-medium text-gray-500 mb-1">…or paste the list</label>
                <textarea
                  value={pasted}
                  onChange={(e) => setPasted(e.target.value)}
                  disabled={uploading}
                  rows={6}
                  placeholder={SAMPLE}
                  className="input font-mono text-xs resize-y"
                />
              </div>

              <div className="flex items-center gap-2">
                <button
                  onClick={() => submitCsv(pasted)}
                  disabled={uploading || !pasted.trim()}
                  className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-40"
                >
                  {uploading ? <Loader2 className="w-4 h-4 animate-spin" /> : <Upload className="w-4 h-4" />}
                  Add to roster
                </button>
                <button
                  onClick={() => setPasted(SAMPLE)}
                  disabled={uploading}
                  className="text-xs text-gray-500 hover:text-gray-800"
                >
                  Use a sample
                </button>
              </div>
            </div>
          )}
        </div>
      )}

      {/* Invite */}
      {canEdit && roster.length > 0 && (
        <div className="card p-5 flex flex-wrap items-center gap-4">
          <div className="flex-1 min-w-[220px]">
            <h2 className="text-sm font-bold text-gray-900">Invite the roster</h2>
            <p className="text-xs text-gray-500 mt-0.5">
              {competitionStatus === "draft"
                ? "Publish the competition first — a draft has nothing for students to join."
                : uninvited > 0
                ? `${uninvited} student${uninvited === 1 ? "" : "s"} haven't been emailed yet. They get the join details${inviteCode ? ` and the code ${inviteCode}` : ""}, plus a push if they already have the app.`
                : "Everyone on this roster has been invited. Adding more students enables this again."}
            </p>
          </div>
          <button
            onClick={sendInvites}
            disabled={inviting || uninvited === 0 || competitionStatus === "draft"}
            className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-40 flex-shrink-0"
          >
            {inviting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Mail className="w-4 h-4" />}
            Send {uninvited > 0 ? uninvited : ""} invite{uninvited === 1 ? "" : "s"}
          </button>
        </div>
      )}

      {/* The list */}
      <div className="card p-0 overflow-hidden">
        <div className="px-5 py-4 border-b border-gray-100 flex flex-wrap items-center gap-3">
          <h2 className="text-sm font-bold text-gray-900">
            Roster <span className="text-gray-400 font-medium">({roster.length})</span>
          </h2>
          <div className="relative ml-auto w-full sm:w-64">
            <Search className="w-4 h-4 text-gray-400 absolute left-3 top-1/2 -translate-y-1/2" />
            <input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search the roster"
              className="input pl-9"
            />
          </div>
        </div>

        {filtered.length === 0 ? (
          <EmptyState
            icon={Users}
            title={roster.length === 0 ? "No roster yet" : "Nobody matches that search"}
            description={
              roster.length === 0
                ? "Upload your class list so you can invite students directly and see who never showed up — instead of hoping they find the join code."
                : undefined
            }
          />
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-gray-100 bg-gray-50">
                  <th className="text-left px-5 py-3 font-semibold text-gray-600">Student</th>
                  <th className="text-left px-5 py-3 font-semibold text-gray-600 hidden sm:table-cell">ID</th>
                  <th className="text-left px-5 py-3 font-semibold text-gray-600">Invite</th>
                  <th className="text-left px-5 py-3 font-semibold text-gray-600">Turned up</th>
                  <th className="text-right px-5 py-3 font-semibold text-gray-600">Score</th>
                  {canEdit && <th className="w-12" />}
                </tr>
              </thead>
              <tbody className="divide-y divide-gray-50">
                {filtered.map((entry) => {
                  const result = statusByEmail.get(entry.email);
                  const status = result?.status ?? "no_show";
                  const badge = STATUS_BADGE[status];

                  return (
                    <tr key={entry.id} className="hover:bg-gray-50">
                      <td className="px-5 py-3">
                        <div className="flex items-center gap-3 min-w-0">
                          <div className={cn(
                            "w-8 h-8 rounded-full flex items-center justify-center font-semibold text-xs flex-shrink-0",
                            entry.user_id ? "bg-primary/10 text-primary" : "bg-gray-100 text-gray-400",
                          )}>
                            {(entry.full_name || entry.email).slice(0, 1).toUpperCase()}
                          </div>
                          <div className="min-w-0">
                            <p className="font-medium text-gray-900 truncate">
                              {entry.full_name || entry.email}
                            </p>
                            <p className="text-xs text-gray-400 truncate">
                              {entry.full_name ? entry.email : entry.user_id ? "Has an ExamSaver account" : "No account yet"}
                            </p>
                          </div>
                        </div>
                      </td>
                      <td className="px-5 py-3 text-gray-500 hidden sm:table-cell">
                        {entry.external_id || "—"}
                      </td>
                      <td className="px-5 py-3">
                        {entry.invited_at ? (
                          <span className="inline-flex items-center gap-1.5 text-xs text-gray-500">
                            <MailCheck className="w-3.5 h-3.5 text-success" />
                            {new Date(entry.invited_at).toLocaleDateString("en-GB", {
                              day: "numeric", month: "short",
                            })}
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1.5 text-xs text-gray-400">
                            <Clock className="w-3.5 h-3.5" /> Not sent
                          </span>
                        )}
                      </td>
                      <td className="px-5 py-3">
                        <Badge variant={badge.variant}>{badge.label}</Badge>
                      </td>
                      <td className="px-5 py-3 text-right">
                        {result?.status === "submitted" ? (
                          <span className="font-semibold text-gray-900">{result.percent}%</span>
                        ) : (
                          <span className="text-gray-300">—</span>
                        )}
                      </td>
                      {canEdit && (
                        <td className="px-3 py-3 text-right">
                          <button
                            onClick={() => removeEntry(entry.id)}
                            className="w-7 h-7 rounded-lg flex items-center justify-center text-gray-300 hover:text-danger hover:bg-red-50 transition-colors"
                            aria-label={`Remove ${entry.email}`}
                          >
                            <Trash2 className="w-3.5 h-3.5" />
                          </button>
                        </td>
                      )}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
}
