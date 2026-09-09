"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import {
  Trophy, ListChecks, Eye, Save, Loader2,
  Plus, Trash2, Check, X, ChevronUp, ChevronDown, Copy, AlertCircle,
  Radio, StopCircle, Upload, Sparkles,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import CompetitionNav, { STATUS_META } from "./CompetitionNav";
import TimingControl, { formatTotal } from "@/components/competitions/TimingControl";
import type { Competition, CompetitionQuestion, QuestionDifficulty, QuestionDraft } from "@/types/database";

const DIFFICULTY_OPTIONS: QuestionDifficulty[] = ["easy", "medium", "hard"];
const OPTION_LABELS = ["A", "B", "C", "D"];

// ─── blank question factory ────────────────────────────────────────────────────
function blankQuestion(): Omit<CompetitionQuestion, "id" | "competition_id" | "created_at" | "display_order"> {
  return {
    question_text: "",
    options: ["", "", "", ""],
    correct_option: 0,
    explanation: "",
    topic: "",
    difficulty: "medium",
  };
}

type Tab = "details" | "questions" | "publish";

interface Props {
  orgId: string;
  competition: Competition;
  initialQuestions: CompetitionQuestion[];
}

export default function CompetitionEditor({ orgId, competition: initial, initialQuestions }: Props) {
  const router = useRouter();
  const [tab, setTab] = useState<Tab>("questions");

  // ─── competition details state ───────────────────────────────────────────────
  const [comp, setComp] = useState(initial);
  const [detailsDirty, setDetailsDirty] = useState(false);
  const [savingDetails, setSavingDetails] = useState(false);
  const [detailsError, setDetailsError] = useState<string | null>(null);
  const [detailsSaved, setDetailsSaved] = useState(false);

  function updateComp<K extends keyof Competition>(key: K, value: Competition[K]) {
    setComp((c) => ({ ...c, [key]: value }));
    setDetailsDirty(true);
    setDetailsSaved(false);
  }

  async function saveDetails() {
    setSavingDetails(true);
    setDetailsError(null);
    try {
      const res = await fetch(`/api/org/${orgId}/competitions/${comp.id}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          title: comp.title,
          description: comp.description,
          banner_url: comp.banner_url,
          starts_at: comp.starts_at,
          ends_at: comp.ends_at,
          duration_seconds: comp.duration_seconds,
          seconds_per_question: comp.seconds_per_question,
          visibility: comp.visibility,
          eligibility_email_domain: comp.eligibility_email_domain,
          max_participants: comp.max_participants,
          randomize_questions: comp.randomize_questions,
          randomize_options: comp.randomize_options,
          show_explanations: comp.show_explanations,
        }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error);
      setComp(data);
      setDetailsDirty(false);
      setDetailsSaved(true);
      router.refresh();
    } catch (err) {
      setDetailsError(err instanceof Error ? err.message : "Failed to save");
    } finally {
      setSavingDetails(false);
    }
  }

  // ─── questions state ─────────────────────────────────────────────────────────
  type EditingTarget = string | "new" | `draft-${number}` | null;
  const [questions, setQuestions] = useState<CompetitionQuestion[]>(initialQuestions);
  const [editingId, setEditingId] = useState<EditingTarget>(null);
  const [editDraft, setEditDraft] = useState(blankQuestion());
  const [savingQ, setSavingQ] = useState(false);
  const [qError, setQError] = useState<string | null>(null);
  const [deletingId, setDeletingId] = useState<string | null>(null);

  const isLocked = ["live", "ended", "cancelled"].includes(comp.status);

  function openNew() {
    setEditDraft(blankQuestion());
    setEditingId("new");
    setQError(null);
  }

  function openEdit(q: CompetitionQuestion) {
    setEditDraft({
      question_text: q.question_text,
      options: [...q.options] as [string, string, string, string],
      correct_option: q.correct_option,
      explanation: q.explanation ?? "",
      topic: q.topic ?? "",
      difficulty: q.difficulty,
    });
    setEditingId(q.id);
    setQError(null);
  }

  function cancelEdit() {
    setEditingId(null);
    setQError(null);
  }

  async function saveQuestion() {
    if (!editDraft.question_text.trim()) { setQError("Question text is required"); return; }
    if (editDraft.options.some((o) => !o.trim())) { setQError("All four options must be filled in"); return; }

    // Editing an AI-generated draft is purely local — nothing is persisted
    // until the editor approves it via approveAllDrafts().
    if (typeof editingId === "string" && editingId.startsWith("draft-")) {
      const index = Number(editingId.slice("draft-".length));
      setDrafts((ds) => ds.map((d, i) => (i === index ? editDraft : d)));
      setEditingId(null);
      setQError(null);
      return;
    }

    setSavingQ(true);
    setQError(null);
    try {
      if (editingId === "new") {
        const res = await fetch(`/api/org/${orgId}/competitions/${comp.id}/questions`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ ...editDraft, display_order: questions.length }),
        });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error);
        setQuestions((qs) => [...qs, data]);
      } else {
        const res = await fetch(`/api/org/${orgId}/competitions/${comp.id}/questions/${editingId}`, {
          method: "PATCH",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(editDraft),
        });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error);
        setQuestions((qs) => qs.map((q) => (q.id === editingId ? data : q)));
      }
      setEditingId(null);
      router.refresh();
    } catch (err) {
      setQError(err instanceof Error ? err.message : "Failed to save");
    } finally {
      setSavingQ(false);
    }
  }

  async function deleteQuestion(qId: string) {
    setDeletingId(qId);
    try {
      await fetch(`/api/org/${orgId}/competitions/${comp.id}/questions/${qId}`, { method: "DELETE" });
      setQuestions((qs) => qs.filter((q) => q.id !== qId));
      router.refresh();
    } finally {
      setDeletingId(null);
    }
  }

  async function reorderQuestion(index: number, direction: "up" | "down") {
    const newList = [...questions];
    const swapWith = direction === "up" ? index - 1 : index + 1;
    if (swapWith < 0 || swapWith >= newList.length) return;
    [newList[index], newList[swapWith]] = [newList[swapWith], newList[index]];
    setQuestions(newList);
    // Persist new orders
    await Promise.all(newList.map((q, i) =>
      fetch(`/api/org/${orgId}/competitions/${comp.id}/questions/${q.id}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ display_order: i }),
      })
    ));
  }

  // ─── AI generation from an uploaded document ─────────────────────────────────
  type GenStage = "idle" | "uploading" | "extracting" | "generating" | "error";
  const [genOpen, setGenOpen] = useState(false);
  const [genFile, setGenFile] = useState<File | null>(null);
  const [genCount, setGenCount] = useState(10);
  const [genDifficulty, setGenDifficulty] = useState<QuestionDifficulty>("medium");
  const [genStage, setGenStage] = useState<GenStage>("idle");
  const [genError, setGenError] = useState<string | null>(null);
  const [drafts, setDrafts] = useState<QuestionDraft[]>([]);
  const [approvingAll, setApprovingAll] = useState(false);

  const GEN_STAGE_LABEL: Record<GenStage, string> = {
    idle: "",
    uploading: "Uploading document…",
    extracting: "Extracting text…",
    generating: "Generating questions…",
    error: "",
  };

  function openEditDraft(index: number) {
    setEditDraft(drafts[index]);
    setEditingId(`draft-${index}`);
    setQError(null);
  }

  function discardDraft(index: number) {
    setDrafts((ds) => ds.filter((_, i) => i !== index));
    if (editingId === `draft-${index}`) setEditingId(null);
  }

  async function runGenerate() {
    if (!genFile) { setGenError("Choose a file to upload"); return; }
    setGenError(null);
    setGenStage("uploading");
    try {
      const form = new FormData();
      form.set("file", genFile);
      form.set("title", genFile.name);
      const uploadRes = await fetch(`/api/org/${orgId}/competitions/${comp.id}/questions/generate/upload`, {
        method: "POST",
        body: form,
      });
      const uploadData = await uploadRes.json();
      if (!uploadRes.ok) throw new Error(uploadData.error);
      const materialId = uploadData.material_id as string;

      setGenStage("extracting");
      const deadline = Date.now() + 90_000;
      let status = "processing";
      let statusError: string | null = null;
      while (Date.now() < deadline) {
        await new Promise((r) => setTimeout(r, 1500));
        const statusRes = await fetch(
          `/api/org/${orgId}/competitions/${comp.id}/questions/generate/status?materialId=${materialId}`
        );
        const statusData = await statusRes.json();
        if (!statusRes.ok) throw new Error(statusData.error);
        status = statusData.status;
        statusError = statusData.error_message;
        if (status === "ready" || status === "error") break;
      }
      if (status === "error") throw new Error(statusError || "Failed to process document");
      if (status !== "ready") throw new Error("This document is taking longer than expected. Try again shortly.");

      setGenStage("generating");
      const runRes = await fetch(`/api/org/${orgId}/competitions/${comp.id}/questions/generate/run`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ materialId, count: genCount, difficulty: genDifficulty }),
      });
      const runData = await runRes.json();
      if (!runRes.ok) throw new Error(runData.error);
      if (runData.questions.length === 0) {
        throw new Error("No usable questions came back — try a different document or fewer questions.");
      }
      setDrafts((ds) => [...ds, ...runData.questions]);
      setGenStage("idle");
      setGenFile(null);
    } catch (err) {
      setGenError(err instanceof Error ? err.message : "Generation failed");
      setGenStage("error");
    }
  }

  async function approveAllDrafts() {
    if (drafts.length === 0) return;
    setApprovingAll(true);
    setGenError(null);
    try {
      const res = await fetch(`/api/org/${orgId}/competitions/${comp.id}/questions/bulk`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ questions: drafts }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error);
      setQuestions((qs) => [...qs, ...data]);
      setDrafts([]);
      setGenOpen(false);
      router.refresh();
    } catch (err) {
      setGenError(err instanceof Error ? err.message : "Failed to save questions");
    } finally {
      setApprovingAll(false);
    }
  }

  // ─── publish / status ────────────────────────────────────────────────────────
  const [publishing, setPublishing] = useState(false);
  const [publishError, setPublishError] = useState<string | null>(null);
  const [confirmEnd, setConfirmEnd] = useState(false);

  async function handlePublish() {
    setPublishing(true);
    setPublishError(null);
    try {
      const res = await fetch(`/api/org/${orgId}/competitions/${comp.id}/publish`, { method: "POST" });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error);
      setComp(data);
      router.refresh();
    } catch (err) {
      setPublishError(err instanceof Error ? err.message : "Failed to publish");
    } finally {
      setPublishing(false);
    }
  }

  async function handleUnpublish() {
    setPublishing(true);
    setPublishError(null);
    try {
      const res = await fetch(`/api/org/${orgId}/competitions/${comp.id}/publish`, { method: "DELETE" });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error);
      setComp(data);
      router.refresh();
    } catch (err) {
      setPublishError(err instanceof Error ? err.message : "Failed to unpublish");
    } finally {
      setPublishing(false);
    }
  }

  async function handleStatusChange(action: "go_live" | "end") {
    setPublishing(true);
    setPublishError(null);
    try {
      const res = await fetch(`/api/org/${orgId}/competitions/${comp.id}/status`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ action }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error);
      setComp(data);
      router.refresh();
    } catch (err) {
      setPublishError(err instanceof Error ? err.message : "Action failed");
    } finally {
      setPublishing(false);
    }
  }

  const statusMeta = STATUS_META[comp.status];

  // ─── render ──────────────────────────────────────────────────────────────────
  return (
    <div className="space-y-6 max-w-3xl">
      <CompetitionNav
        orgId={orgId}
        compId={comp.id}
        title={comp.title}
        status={comp.status}
        subtitle={`${questions.length} question${questions.length !== 1 ? "s" : ""}${
          comp.invite_code ? ` · Code: ${comp.invite_code}` : ""
        }`}
      />

      {/* Setup tabs */}
      <div className="flex gap-1 border-b border-gray-100">
        {([
          { id: "questions", label: "Questions",    icon: ListChecks },
          { id: "details",   label: "Details",      icon: Trophy },
          { id: "publish",   label: "Publish",      icon: Eye },
        ] as { id: Tab; label: string; icon: React.ElementType }[]).map(({ id, label, icon: Icon }) => (
          <button
            key={id}
            onClick={() => setTab(id)}
            className={`flex items-center gap-2 px-4 py-2.5 text-sm font-medium border-b-2 transition-all -mb-px ${
              tab === id
                ? "border-primary text-primary"
                : "border-transparent text-gray-500 hover:text-gray-800"
            }`}
          >
            <Icon className="w-4 h-4" />
            {label}
            {id === "questions" && questions.length > 0 && (
              <span className="text-xs bg-primary/10 text-primary rounded-full px-1.5 py-0.5 leading-none">
                {questions.length}
              </span>
            )}
          </button>
        ))}
      </div>

      {/* ── TAB: Questions ── */}
      {tab === "questions" && (
        <div className="space-y-4">
          {!isLocked && (
            <div className="flex justify-end gap-2">
              <button
                onClick={() => setGenOpen((o) => !o)}
                disabled={editingId !== null}
                className="inline-flex items-center gap-2 border border-primary/30 text-primary px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/5 transition-colors disabled:opacity-40"
              >
                <Sparkles className="w-4 h-4" /> Generate from Document
              </button>
              <button
                onClick={openNew}
                disabled={editingId !== null}
                className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-40"
              >
                <Plus className="w-4 h-4" /> Add Question
              </button>
            </div>
          )}

          {!isLocked && genOpen && (
            <div className="card p-5 border-2 border-primary/20 space-y-4">
              <p className="text-sm font-semibold text-primary flex items-center gap-2">
                <Upload className="w-4 h-4" /> Generate questions from a document
              </p>
              <p className="text-xs text-gray-500">
                Upload a past paper, lecture notes, or syllabus — questions are generated for you to review
                and edit before they're added to the competition.
              </p>

              <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
                <div className="sm:col-span-3">
                  <label className="block text-xs font-medium text-gray-500 mb-1">Document</label>
                  <input
                    type="file"
                    accept=".pdf,.docx,.pptx,.txt,.md,.png,.jpg,.jpeg,.webp"
                    onChange={(e) => setGenFile(e.target.files?.[0] ?? null)}
                    disabled={genStage !== "idle" && genStage !== "error"}
                    className="w-full text-sm border border-gray-200 rounded-xl px-3 py-2 file:mr-3 file:py-1 file:px-3 file:rounded-lg file:border-0 file:bg-primary/10 file:text-primary file:text-xs file:font-medium"
                  />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-500 mb-1">Number of questions</label>
                  <input
                    type="number"
                    min={1}
                    max={60}
                    value={genCount}
                    onChange={(e) => setGenCount(Math.min(60, Math.max(1, parseInt(e.target.value) || 1)))}
                    disabled={genStage !== "idle" && genStage !== "error"}
                    className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30"
                  />
                </div>
                <div>
                  <label className="block text-xs font-medium text-gray-500 mb-1">Difficulty</label>
                  <select
                    value={genDifficulty}
                    onChange={(e) => setGenDifficulty(e.target.value as QuestionDifficulty)}
                    disabled={genStage !== "idle" && genStage !== "error"}
                    className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 bg-white"
                  >
                    {DIFFICULTY_OPTIONS.map((d) => (
                      <option key={d} value={d}>{d.charAt(0).toUpperCase() + d.slice(1)}</option>
                    ))}
                  </select>
                </div>
                <div className="flex items-end">
                  <button
                    onClick={runGenerate}
                    disabled={!genFile || (genStage !== "idle" && genStage !== "error")}
                    className="w-full inline-flex items-center justify-center gap-2 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 disabled:opacity-40 transition-colors"
                  >
                    {genStage !== "idle" && genStage !== "error" ? (
                      <Loader2 className="w-4 h-4 animate-spin" />
                    ) : (
                      <Sparkles className="w-4 h-4" />
                    )}
                    Generate
                  </button>
                </div>
              </div>

              {genStage !== "idle" && genStage !== "error" && (
                <p className="text-sm text-gray-500 flex items-center gap-2">
                  <Loader2 className="w-3.5 h-3.5 animate-spin" /> {GEN_STAGE_LABEL[genStage]}
                </p>
              )}
              {genError && (
                <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{genError}</p>
              )}
            </div>
          )}

          {drafts.length > 0 && (
            <div className="space-y-3">
              <div className="flex items-center justify-between">
                <p className="text-sm font-semibold text-gray-700">
                  {drafts.length} generated question{drafts.length !== 1 ? "s" : ""} — review before adding
                </p>
                <button
                  onClick={approveAllDrafts}
                  disabled={approvingAll || editingId !== null}
                  className="inline-flex items-center gap-2 bg-green-600 text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-green-700 disabled:opacity-40 transition-colors"
                >
                  {approvingAll ? <Loader2 className="w-4 h-4 animate-spin" /> : <Check className="w-4 h-4" />}
                  Add All to Competition
                </button>
              </div>
              {drafts.map((d, index) =>
                editingId === `draft-${index}` ? (
                  <QuestionForm
                    key={index}
                    draft={editDraft}
                    onChange={setEditDraft}
                    onSave={saveQuestion}
                    onCancel={cancelEdit}
                    saving={false}
                    error={qError}
                    label={`Generated Question ${index + 1}`}
                  />
                ) : (
                  <div key={index} className="card p-4 border border-dashed border-primary/30">
                    <p className="text-sm font-medium text-gray-900 leading-snug">{d.question_text}</p>
                    <div className="mt-2 grid grid-cols-2 gap-1">
                      {d.options.map((opt, i) => (
                        <div
                          key={i}
                          className={`text-xs px-2 py-1 rounded-lg ${
                            i === d.correct_option
                              ? "bg-green-100 text-green-700 font-medium"
                              : "bg-gray-50 text-gray-500"
                          }`}
                        >
                          {OPTION_LABELS[i]}. {opt}
                        </div>
                      ))}
                    </div>
                    <div className="mt-3 flex items-center gap-2">
                      <button
                        onClick={() => openEditDraft(index)}
                        disabled={editingId !== null}
                        className="text-xs font-medium text-primary hover:underline disabled:opacity-40"
                      >
                        Edit
                      </button>
                      <button
                        onClick={() => discardDraft(index)}
                        disabled={editingId !== null}
                        className="text-xs font-medium text-gray-400 hover:text-red-500 disabled:opacity-40"
                      >
                        Discard
                      </button>
                    </div>
                  </div>
                )
              )}
            </div>
          )}

          {questions.length === 0 && drafts.length === 0 && editingId !== "new" && (
            <div className="card flex flex-col items-center justify-center py-16 text-center">
              <ListChecks className="w-10 h-10 text-gray-300 mb-3" />
              <p className="font-semibold text-gray-700">No questions yet</p>
              <p className="text-sm text-gray-400 mt-1">Add your first question to get started</p>
            </div>
          )}

          {/* New question form (inline at top) */}
          {editingId === "new" && (
            <QuestionForm
              draft={editDraft}
              onChange={setEditDraft}
              onSave={saveQuestion}
              onCancel={cancelEdit}
              saving={savingQ}
              error={qError}
              label="New Question"
            />
          )}

          {/* Existing questions */}
          <div className="space-y-3">
            {questions.map((q, index) => (
              <div key={q.id}>
                {editingId === q.id ? (
                  <QuestionForm
                    draft={editDraft}
                    onChange={setEditDraft}
                    onSave={saveQuestion}
                    onCancel={cancelEdit}
                    saving={savingQ}
                    error={qError}
                    label={`Question ${index + 1}`}
                  />
                ) : (
                  <QuestionCard
                    question={q}
                    index={index}
                    total={questions.length}
                    locked={isLocked}
                    deleting={deletingId === q.id}
                    onEdit={() => openEdit(q)}
                    onDelete={() => deleteQuestion(q.id)}
                    onMoveUp={() => reorderQuestion(index, "up")}
                    onMoveDown={() => reorderQuestion(index, "down")}
                  />
                )}
              </div>
            ))}
          </div>
        </div>
      )}

      {/* ── TAB: Details ── */}
      {tab === "details" && (
        <div className="card p-6 space-y-5">
          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Title</label>
            <input
              value={comp.title}
              onChange={(e) => updateComp("title", e.target.value)}
              disabled={isLocked}
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 disabled:bg-gray-50"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Description</label>
            <textarea
              value={comp.description ?? ""}
              onChange={(e) => updateComp("description", e.target.value)}
              disabled={isLocked}
              rows={3}
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 resize-none disabled:bg-gray-50"
            />
          </div>

          <div className="grid grid-cols-2 gap-4">
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1.5">Start</label>
              <input
                type="datetime-local"
                value={comp.starts_at ? comp.starts_at.slice(0, 16) : ""}
                onChange={(e) => updateComp("starts_at", e.target.value ? new Date(e.target.value).toISOString() : null)}
                disabled={isLocked}
                className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 disabled:bg-gray-50"
              />
            </div>
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1.5">End</label>
              <input
                type="datetime-local"
                value={comp.ends_at ? comp.ends_at.slice(0, 16) : ""}
                onChange={(e) => updateComp("ends_at", e.target.value ? new Date(e.target.value).toISOString() : null)}
                disabled={isLocked}
                className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 disabled:bg-gray-50"
              />
            </div>
          </div>

          <p className="text-xs text-gray-500 -mt-2">
            {comp.starts_at
              ? comp.ends_at
                ? "This competition goes live and ends on its own at these times — nobody has to be at a screen."
                : "It goes live on its own at the start time. Without an end time it stays open until you end it manually."
              : "Set a start time and it goes live on its own; otherwise you'll need to press Go Live yourself."}
          </p>

          <TimingControl
            secondsPerQuestion={comp.seconds_per_question}
            durationSeconds={comp.duration_seconds}
            questionCount={questions.length}
            disabled={isLocked}
            onChange={(next) => {
              setComp((c) => ({
                ...c,
                seconds_per_question: next.seconds_per_question,
                duration_seconds: next.duration_seconds,
              }));
              setDetailsDirty(true);
              setDetailsSaved(false);
            }}
          />

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Max Participants</label>
            <input
              type="number"
              min="1"
              value={comp.max_participants ?? ""}
              onChange={(e) => updateComp("max_participants", e.target.value ? parseInt(e.target.value) : null)}
              disabled={isLocked}
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 disabled:bg-gray-50"
            />
          </div>

          {detailsError && (
            <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{detailsError}</p>
          )}

          {!isLocked && (
            <div className="flex items-center gap-3">
              <button
                onClick={saveDetails}
                disabled={savingDetails || !detailsDirty}
                className="inline-flex items-center gap-2 bg-primary text-white px-5 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 disabled:opacity-40 transition-colors"
              >
                {savingDetails ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                Save Changes
              </button>
              {detailsSaved && (
                <span className="text-sm text-green-600 flex items-center gap-1">
                  <Check className="w-4 h-4" /> Saved
                </span>
              )}
            </div>
          )}
        </div>
      )}

      {/* ── TAB: Publish ── */}
      {tab === "publish" && (
        <div className="space-y-4">
          {/* Summary card */}
          <div className="card p-6 space-y-4">
            <h2 className="text-base font-semibold text-gray-900">Competition Summary</h2>
            <dl className="grid grid-cols-2 gap-4 text-sm">
              {[
                { label: "Title",          value: comp.title },
                { label: "Status",         value: <Badge variant={statusMeta.variant}>{statusMeta.label}</Badge> },
                { label: "Questions",      value: `${questions.length}` },
                {
                  label: "Timing",
                  value: comp.seconds_per_question
                    ? `${comp.seconds_per_question}s per question · ${formatTotal(comp.duration_seconds)} total`
                    : `${formatTotal(comp.duration_seconds)} for the whole quiz`,
                },
                { label: "Visibility",     value: comp.visibility === "invite_only" ? "Invite Only" : "Public" },
                { label: "Invite Code",    value: comp.invite_code ? (
                  <span className="flex items-center gap-2">
                    <code className="font-mono bg-gray-100 px-2 py-0.5 rounded text-xs">{comp.invite_code}</code>
                    <button
                      onClick={() => navigator.clipboard.writeText(comp.invite_code!)}
                      className="text-gray-400 hover:text-primary transition-colors"
                    >
                      <Copy className="w-3.5 h-3.5" />
                    </button>
                  </span>
                ) : "N/A" },
                { label: "Starts",         value: comp.starts_at ? new Date(comp.starts_at).toLocaleString() : "Not set" },
                { label: "Ends",           value: comp.ends_at   ? new Date(comp.ends_at).toLocaleString()   : "Not set" },
                { label: "Max Students",   value: comp.max_participants ? `${comp.max_participants}` : "Unlimited" },
                { label: "Domain Lock",    value: comp.eligibility_email_domain ? `@${comp.eligibility_email_domain}` : "None" },
              ].map(({ label, value }) => (
                <div key={label}>
                  <dt className="text-xs font-medium text-gray-400 uppercase tracking-wide">{label}</dt>
                  <dd className="mt-0.5 text-gray-800 font-medium">{value}</dd>
                </div>
              ))}
            </dl>
          </div>

          {/* Readiness checklist */}
          <div className="card p-6 space-y-3">
            <h2 className="text-base font-semibold text-gray-900">Pre-publish Checklist</h2>
            {[
              { label: "At least 1 question added",   ok: questions.length >= 1 },
              { label: "Title is set",                ok: !!comp.title.trim() },
              { label: "Timing configured",           ok: comp.duration_seconds >= 30 },
              { label: "Start time set",              ok: !!comp.starts_at },
              { label: "End window set",              ok: !!comp.ends_at },
            ].map(({ label, ok }) => (
              <div key={label} className="flex items-center gap-2 text-sm">
                <div className={`w-5 h-5 rounded-full flex items-center justify-center flex-shrink-0 ${ok ? "bg-green-100" : "bg-gray-100"}`}>
                  {ok ? <Check className="w-3 h-3 text-green-600" /> : <X className="w-3 h-3 text-gray-400" />}
                </div>
                <span className={ok ? "text-gray-700" : "text-gray-400"}>{label}</span>
              </div>
            ))}
          </div>

          {publishError && (
            <div className="bg-red-50 border border-red-100 text-red-700 text-sm rounded-xl px-4 py-3 flex items-center gap-2">
              <AlertCircle className="w-4 h-4 flex-shrink-0" />
              {publishError}
            </div>
          )}

          {/* Action buttons */}
          {comp.status === "draft" && (
            <button
              onClick={handlePublish}
              disabled={publishing || questions.length === 0}
              className="w-full py-3 bg-primary text-white rounded-xl font-semibold text-sm hover:bg-primary/90 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
            >
              {publishing ? <Loader2 className="w-4 h-4 animate-spin" /> : <Eye className="w-4 h-4" />}
              Publish Competition
            </button>
          )}
          {comp.status === "published" && (
            <div className="space-y-3">
              <div className="bg-blue-50 border border-blue-100 rounded-xl px-4 py-3 flex items-center gap-2 text-sm text-blue-700">
                <Check className="w-4 h-4 flex-shrink-0" />
                Published. Students can join using the invite code.{" "}
                {comp.starts_at
                  ? "It opens automatically at the scheduled start time — or press Go Live to start it now."
                  : "Click \u201cGo Live\u201d when you\u2019re ready to open the quiz."}
              </div>
              <button
                onClick={() => handleStatusChange("go_live")}
                disabled={publishing}
                className="w-full py-3 bg-green-600 text-white rounded-xl font-semibold text-sm hover:bg-green-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
              >
                {publishing ? <Loader2 className="w-4 h-4 animate-spin" /> : <Radio className="w-4 h-4" />}
                Go Live
              </button>
              <button
                onClick={handleUnpublish}
                disabled={publishing}
                className="px-4 py-2 border border-amber-300 text-amber-700 rounded-xl text-sm font-medium hover:bg-amber-50 transition-colors disabled:opacity-50"
              >
                Unpublish (back to draft)
              </button>
            </div>
          )}
          {comp.status === "live" && (
            <div className="space-y-3">
              <div className="bg-green-50 border border-green-100 rounded-xl px-4 py-3 flex items-center gap-2 text-sm text-green-700">
                <span className="w-2 h-2 rounded-full bg-green-500 animate-pulse flex-shrink-0" />
                Competition is live. Students are currently taking the quiz.
              </div>

              {!confirmEnd ? (
                <button
                  onClick={() => setConfirmEnd(true)}
                  disabled={publishing}
                  className="w-full py-3 bg-red-600 text-white rounded-xl font-semibold text-sm hover:bg-red-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
                >
                  <StopCircle className="w-4 h-4" />
                  End Competition
                </button>
              ) : (
                <div className="rounded-xl border border-red-200 bg-red-50 p-4 space-y-3">
                  <div className="flex items-start gap-2 text-sm text-red-700">
                    <AlertCircle className="w-4 h-4 flex-shrink-0 mt-0.5" />
                    <p>
                      <strong>This cannot be undone.</strong> Ending the competition will close the quiz
                      for all students immediately, including anyone currently mid-attempt.
                    </p>
                  </div>
                  <div className="flex gap-2">
                    <button
                      onClick={() => { handleStatusChange("end"); setConfirmEnd(false); }}
                      disabled={publishing}
                      className="flex-1 py-2.5 bg-red-600 text-white rounded-xl font-semibold text-sm hover:bg-red-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
                    >
                      {publishing ? <Loader2 className="w-4 h-4 animate-spin" /> : <StopCircle className="w-4 h-4" />}
                      Yes, end it
                    </button>
                    <button
                      onClick={() => setConfirmEnd(false)}
                      disabled={publishing}
                      className="flex-1 py-2.5 border border-gray-200 text-gray-700 rounded-xl font-medium text-sm hover:bg-gray-50 transition-colors disabled:opacity-50"
                    >
                      Cancel
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}
          {comp.status === "ended" && (
            <div className="bg-gray-50 border border-gray-200 rounded-xl px-4 py-3 text-sm text-gray-600">
              Competition has ended. Results are now visible to participants.
            </div>
          )}
        </div>
      )}
    </div>
  );
}

// ─── QuestionCard ─────────────────────────────────────────────────────────────
interface QuestionCardProps {
  question: CompetitionQuestion;
  index: number;
  total: number;
  locked: boolean;
  deleting: boolean;
  onEdit: () => void;
  onDelete: () => void;
  onMoveUp: () => void;
  onMoveDown: () => void;
}

function QuestionCard({ question, index, total, locked, deleting, onEdit, onDelete, onMoveUp, onMoveDown }: QuestionCardProps) {
  const diffColors: Record<QuestionDifficulty, string> = {
    easy:   "bg-green-100 text-green-700",
    medium: "bg-amber-100 text-amber-700",
    hard:   "bg-red-100 text-red-700",
  };

  return (
    <div className="card p-4 group">
      <div className="flex items-start gap-3">
        {/* Index + reorder */}
        <div className="flex flex-col items-center gap-0.5 flex-shrink-0 pt-0.5">
          <span className="text-xs font-bold text-gray-400 w-6 text-center">{index + 1}</span>
          {!locked && (
            <>
              <button onClick={onMoveUp} disabled={index === 0} className="w-5 h-5 flex items-center justify-center rounded text-gray-300 hover:text-gray-600 disabled:opacity-0 transition-colors">
                <ChevronUp className="w-3.5 h-3.5" />
              </button>
              <button onClick={onMoveDown} disabled={index === total - 1} className="w-5 h-5 flex items-center justify-center rounded text-gray-300 hover:text-gray-600 disabled:opacity-0 transition-colors">
                <ChevronDown className="w-3.5 h-3.5" />
              </button>
            </>
          )}
        </div>

        {/* Question content */}
        <div className="flex-1 min-w-0">
          <p className="text-sm font-medium text-gray-900 leading-snug">{question.question_text}</p>
          <div className="mt-2 grid grid-cols-2 gap-1">
            {question.options.map((opt, i) => (
              <div
                key={i}
                className={`text-xs px-2 py-1 rounded-lg ${
                  i === question.correct_option
                    ? "bg-green-100 text-green-700 font-medium"
                    : "bg-gray-50 text-gray-500"
                }`}
              >
                {OPTION_LABELS[i]}. {opt}
              </div>
            ))}
          </div>
          {question.explanation && (
            <p className="text-xs text-gray-400 mt-2 italic">{question.explanation}</p>
          )}
        </div>

        {/* Right side */}
        <div className="flex flex-col items-end gap-2 flex-shrink-0">
          <span className={`text-xs px-2 py-0.5 rounded-full font-medium ${diffColors[question.difficulty]}`}>
            {question.difficulty}
          </span>
          {!locked && (
            <div className="flex items-center gap-1 opacity-0 group-hover:opacity-100 transition-opacity">
              <button
                onClick={onEdit}
                className="w-7 h-7 flex items-center justify-center rounded-lg text-gray-400 hover:text-primary hover:bg-primary/10 transition-colors text-xs"
              >
                Edit
              </button>
              <button
                onClick={onDelete}
                disabled={deleting}
                className="w-7 h-7 flex items-center justify-center rounded-lg text-gray-400 hover:text-red-500 hover:bg-red-50 transition-colors"
              >
                {deleting ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Trash2 className="w-3.5 h-3.5" />}
              </button>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

// ─── QuestionForm ─────────────────────────────────────────────────────────────
interface QuestionFormProps {
  draft: ReturnType<typeof blankQuestion>;
  onChange: (d: ReturnType<typeof blankQuestion>) => void;
  onSave: () => void;
  onCancel: () => void;
  saving: boolean;
  error: string | null;
  label: string;
}

function QuestionForm({ draft, onChange, onSave, onCancel, saving, error, label }: QuestionFormProps) {
  function setOpt(i: number, val: string) {
    const next = [...draft.options] as [string, string, string, string];
    next[i] = val;
    onChange({ ...draft, options: next });
  }

  return (
    <div className="card p-5 border-2 border-primary/20 space-y-4">
      <p className="text-sm font-semibold text-primary">{label}</p>

      {/* Question text */}
      <div>
        <label className="block text-xs font-medium text-gray-500 mb-1">Question <span className="text-red-400">*</span></label>
        <textarea
          value={draft.question_text}
          onChange={(e) => onChange({ ...draft, question_text: e.target.value })}
          rows={2}
          placeholder="Type your question here…"
          className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 resize-none"
        />
      </div>

      {/* Options */}
      <div>
        <label className="block text-xs font-medium text-gray-500 mb-2">
          Options — click the circle to mark the correct answer
        </label>
        <div className="space-y-2">
          {draft.options.map((opt, i) => (
            <div key={i} className="flex items-center gap-2">
              <button
                type="button"
                onClick={() => onChange({ ...draft, correct_option: i })}
                className={`w-7 h-7 rounded-full border-2 flex items-center justify-center flex-shrink-0 text-xs font-bold transition-all ${
                  draft.correct_option === i
                    ? "border-green-500 bg-green-500 text-white"
                    : "border-gray-200 text-gray-400 hover:border-green-300"
                }`}
                title="Mark as correct"
              >
                {OPTION_LABELS[i]}
              </button>
              <input
                value={opt}
                onChange={(e) => setOpt(i, e.target.value)}
                placeholder={`Option ${OPTION_LABELS[i]}`}
                className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30"
              />
            </div>
          ))}
        </div>
        <p className="text-xs text-gray-400 mt-1.5">
          Green circle = correct answer.{" "}
          {OPTION_LABELS[draft.correct_option]} is currently marked correct.
        </p>
      </div>

      {/* Meta row */}
      <div className="grid grid-cols-2 gap-3">
        <div>
          <label className="block text-xs font-medium text-gray-500 mb-1">Topic</label>
          <input
            value={draft.topic ?? ""}
            onChange={(e) => onChange({ ...draft, topic: e.target.value })}
            placeholder="e.g. Anatomy, Physiology"
            className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30"
          />
        </div>
        <div>
          <label className="block text-xs font-medium text-gray-500 mb-1">Difficulty</label>
          <select
            value={draft.difficulty}
            onChange={(e) => onChange({ ...draft, difficulty: e.target.value as QuestionDifficulty })}
            className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 bg-white"
          >
            {DIFFICULTY_OPTIONS.map((d) => (
              <option key={d} value={d}>{d.charAt(0).toUpperCase() + d.slice(1)}</option>
            ))}
          </select>
        </div>
      </div>

      {/* Explanation */}
      <div>
        <label className="block text-xs font-medium text-gray-500 mb-1">
          Explanation <span className="text-gray-300 font-normal">(shown after submission)</span>
        </label>
        <textarea
          value={draft.explanation ?? ""}
          onChange={(e) => onChange({ ...draft, explanation: e.target.value })}
          rows={2}
          placeholder="Why is this the correct answer?"
          className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 resize-none"
        />
      </div>

      {error && (
        <p className="text-sm text-red-600 bg-red-50 rounded-xl px-3 py-2">{error}</p>
      )}

      <div className="flex items-center gap-2">
        <button
          type="button"
          onClick={onSave}
          disabled={saving}
          className="inline-flex items-center gap-1.5 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 disabled:opacity-50"
        >
          {saving ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Check className="w-3.5 h-3.5" />}
          Save Question
        </button>
        <button
          type="button"
          onClick={onCancel}
          className="inline-flex items-center gap-1.5 text-gray-600 px-4 py-2 rounded-xl text-sm font-medium hover:bg-gray-100"
        >
          <X className="w-3.5 h-3.5" /> Cancel
        </button>
      </div>
    </div>
  );
}
