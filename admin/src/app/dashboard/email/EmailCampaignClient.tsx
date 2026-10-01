"use client";

import { useState } from "react";
import {
  CheckCircle2,
  Eye,
  Info,
  LayoutTemplate,
  Loader2,
  Mail,
  Send,
  ShieldCheck,
  Sparkles,
  Upload,
  Users,
  X,
  XCircle,
} from "lucide-react";
import Badge from "@/components/ui/Badge";
import { cn, formatDateTime, formatNumber } from "@/lib/utils";
import { CAMPAIGN_TEMPLATES, createCampaignHtml, type GeneratedCampaignContent } from "./campaignTemplates";

const PLAN_STATUS_OPTIONS = ["active", "trialing", "past_due", "cancelled", "expired"] as const;

const ENGAGEMENT_AUDIENCE_OPTIONS = [
  { value: "all", label: "All app users", description: "No activity restriction." },
  { value: "reengagement", label: "Re-engagement (recommended)", description: "Inactive or never engaged." },
  { value: "inactive", label: "Inactive users", description: "Have not opened the app in the selected period." },
  { value: "never_engaged", label: "Never engaged", description: "No session or feature visit." },
] as const;

type EngagementAudience = (typeof ENGAGEMENT_AUDIENCE_OPTIONS)[number]["value"];

type CampaignResponse = {
  dry_run?: boolean;
  ok?: boolean;
  error?: string;
  campaign_id?: string;
  target_contacts?: number;
  emails_sent?: number;
  emails_failed?: number;
  errors?: string[];
  unmatched_emails?: string[];
};

type ImportResponse = {
  error?: string;
  inserted?: number;
  already_existed?: number;
  invalid?: number;
};

type AiDraftResponse = {
  error?: string;
  subject?: string;
  from_name?: string;
  preheader?: string;
  eyebrow?: string;
  headline?: string;
  intro?: string;
  highlight?: string;
  steps?: string[];
  cta?: string;
  closing?: string;
};

type CampaignRow = {
  id: string;
  subject: string;
  status: "draft" | "sending" | "sent" | "failed";
  target_count: number;
  sent_count: number;
  failed_count: number;
  created_at: string;
  sent_at: string | null;
};

type Props = {
  data: {
    stats: { totalContacts: number; appUsers: number; imported: number; unsubscribed: number };
    importBatches: string[];
    recentCampaigns: CampaignRow[];
  };
};

/**
 * Recipient targeting list — commas, spaces, semicolons, or new lines.
 *
 * Stricter than parseEmails() below (which feeds the contact importer): tokens
 * without an "@" are dropped rather than passed through, so a stray word can't
 * silently become a "recipient" that then reports as unmatched.
 */
function parseRecipientEmails(input: string): string[] {
  return Array.from(
    new Set(
      input
        .split(/[\s,;]+/)
        .map((value) => value.trim().toLowerCase())
        .filter((value) => value.includes("@"))
    )
  );
}

function parseCountryCodes(input: string): string[] {
  return Array.from(
    new Set(
      input
        .split(/[\s,]+/)
        .map((value) => value.trim().toUpperCase())
        .filter(Boolean)
    )
  );
}

function parseEmails(input: string): string[] {
  return Array.from(
    new Set(input.split(/[\s,]+/).map((value) => value.trim()).filter(Boolean))
  );
}

export default function EmailCampaignClient({ data }: Props) {
  const [subject, setSubject] = useState(CAMPAIGN_TEMPLATES[0].subject);
  const [fromName, setFromName] = useState(CAMPAIGN_TEMPLATES[0].fromName);
  const [specificEmails, setSpecificEmails] = useState("");
  const [htmlBody, setHtmlBody] = useState(CAMPAIGN_TEMPLATES[0].html);
  const [selectedTemplateId, setSelectedTemplateId] = useState(CAMPAIGN_TEMPLATES[0].id);
  const [aiBrief, setAiBrief] = useState("");
  const [aiWriting, setAiWriting] = useState(false);
  const [aiError, setAiError] = useState<string | null>(null);
  const [includeAppUsers, setIncludeAppUsers] = useState(true);
  const [planStatuses, setPlanStatuses] = useState<string[]>([]);
  const [countryInput, setCountryInput] = useState("");
  const [minLastSeenAt, setMinLastSeenAt] = useState("");
  const [engagementAudience, setEngagementAudience] = useState<EngagementAudience>("all");
  const [inactiveDays, setInactiveDays] = useState("14");
  const [importBatch, setImportBatch] = useState("");
  const [limit, setLimit] = useState("1000");
  const [activeAction, setActiveAction] = useState<"preview" | "send" | null>(null);
  const [result, setResult] = useState<CampaignResponse | null>(null);
  const [audiencePreview, setAudiencePreview] = useState<{ count: number; key: string } | null>(null);
  const [formError, setFormError] = useState<string | null>(null);
  const [showEmailPreview, setShowEmailPreview] = useState(false);

  const [importText, setImportText] = useState("");
  const [importBatchLabel, setImportBatchLabel] = useState("");
  const [importing, setImporting] = useState(false);
  const [importResult, setImportResult] = useState<ImportResponse | null>(null);
  const [importBatches, setImportBatches] = useState<string[]>(data.importBatches);

  const parsedImportEmails = parseEmails(importText);
  const explicitRecipients = parseRecipientEmails(specificEmails);
  const countryCodes = parseCountryCodes(countryInput);
  const audienceKey = JSON.stringify({
    explicitRecipients,
    includeAppUsers,
    planStatuses,
    countryCodes,
    minLastSeenAt,
    engagementAudience,
    inactiveDays,
    importBatch,
    limit,
  });
  const audiencePreviewIsCurrent = audiencePreview?.key === audienceKey;

  const audienceSummary = explicitRecipients.length > 0
    ? [`${formatNumber(explicitRecipients.length)} specific ${explicitRecipients.length === 1 ? "address" : "addresses"}`]
    : [
      ...(includeAppUsers ? [
        engagementAudience === "all"
          ? "All app users"
          : `${ENGAGEMENT_AUDIENCE_OPTIONS.find((option) => option.value === engagementAudience)?.label} · ${inactiveDays || 14} days`,
      ] : []),
      ...(planStatuses.length > 0 ? [`Plan: ${planStatuses.join(", ")}`] : []),
      ...(countryCodes.length > 0 ? [`Country: ${countryCodes.join(", ")}`] : []),
      ...(importBatch ? [`Imported: ${importBatch}`] : []),
    ];

  function togglePlanStatus(status: string) {
    setPlanStatuses((current) =>
      current.includes(status) ? current.filter((value) => value !== status) : [...current, status]
    );
  }

  function applyTemplate(templateId: (typeof CAMPAIGN_TEMPLATES)[number]["id"]) {
    const template = CAMPAIGN_TEMPLATES.find((item) => item.id === templateId);
    if (!template) return;
    setSelectedTemplateId(template.id);
    setSubject(template.subject);
    setFromName(template.fromName);
    setHtmlBody(template.html);
    setFormError(null);
  }

  async function createAiDraft() {
    if (aiBrief.trim().length < 12) {
      setAiError("Describe the campaign in at least a sentence so the writer has something useful to work with.");
      return;
    }
    setAiWriting(true);
    setAiError(null);
    try {
      const response = await fetch("/api/admin/email-campaign/draft", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ brief: aiBrief, audience: audienceSummary.join(" · ") }),
      });
      const draft = (await response.json().catch(() => null)) as AiDraftResponse | null;
      if (!response.ok || !draft) {
        setAiError(draft?.error ?? "Could not create an email draft. Please try again.");
        return;
      }
      if (!Array.isArray(draft.steps) || draft.steps.length !== 3 || !draft.subject || !draft.from_name ||
          !draft.preheader || !draft.eyebrow || !draft.headline || !draft.intro || !draft.highlight ||
          !draft.cta || !draft.closing) {
        setAiError("The AI draft was incomplete. Please try again.");
        return;
      }
      const content: GeneratedCampaignContent = {
        subject: draft.subject,
        fromName: draft.from_name,
        preheader: draft.preheader,
        eyebrow: draft.eyebrow,
        headline: draft.headline,
        intro: draft.intro,
        highlight: draft.highlight,
        steps: draft.steps as [string, string, string],
        cta: draft.cta,
        closing: draft.closing,
      };
      setSelectedTemplateId("reengagement");
      setSubject(content.subject);
      setFromName(content.fromName);
      setHtmlBody(createCampaignHtml(content));
      setFormError(null);
    } finally {
      setAiWriting(false);
    }
  }

  async function submitCampaign(dryRun: boolean) {
    if (!subject.trim() || !htmlBody.trim()) {
      setFormError("Subject and email body are both required.");
      return;
    }
    if (!htmlBody.includes("{{unsubscribe_url}}")) {
      setFormError("The email body must include an {{unsubscribe_url}} link.");
      return;
    }
    if (explicitRecipients.length === 0 && !includeAppUsers && !importBatch) {
      setFormError("Choose specific recipients, app users, an import batch, or a combination.");
      return;
    }

    setFormError(null);
    setActiveAction(dryRun ? "preview" : "send");

    try {
      const response = await fetch("/api/admin/email-campaign", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          subject,
          from_name: fromName.trim() || undefined,
          html_body: htmlBody,
          limit,
          dry_run: dryRun,
          // An explicit recipient list overrides every other filter server-side,
          // so send it alone to keep the request honest about what it targets.
          segment_filter: explicitRecipients.length > 0
            ? { emails: explicitRecipients }
            : {
              include_app_users: includeAppUsers,
              ...(planStatuses.length > 0 ? { plan_status: planStatuses } : {}),
              ...(countryCodes.length > 0 ? { country_code: countryCodes } : {}),
              ...(minLastSeenAt ? { min_last_seen_at: new Date(minLastSeenAt).toISOString() } : {}),
              ...(engagementAudience !== "all" ? {
                engagement_state: engagementAudience,
                inactive_days: inactiveDays,
              } : {}),
              ...(importBatch ? { import_batch: importBatch } : {}),
            },
        }),
      });

      const payload = (await response.json().catch(() => null)) as CampaignResponse | null;

      if (!response.ok) {
        setResult(payload);
        setFormError(payload?.error ?? "Campaign request failed.");
        return;
      }

      setResult(payload);
      if (dryRun) {
        setAudiencePreview({ count: payload?.target_contacts ?? 0, key: audienceKey });
      }
    } finally {
      setActiveAction(null);
    }
  }

  async function submitImport() {
    if (parsedImportEmails.length === 0) {
      setImportResult({ error: "Paste at least one email address." });
      return;
    }
    if (!importBatchLabel.trim()) {
      setImportResult({ error: "Give this import batch a label, e.g. medquiz-migration." });
      return;
    }

    setImporting(true);
    try {
      const response = await fetch("/api/admin/contacts/import", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          emails: parsedImportEmails,
          import_batch: importBatchLabel.trim(),
        }),
      });

      const payload = (await response.json().catch(() => null)) as ImportResponse | null;
      setImportResult(payload);
      if (response.ok) {
        const newBatch = importBatchLabel.trim();
        setImportText("");
        setImportBatches((current) => (current.includes(newBatch) ? current : [...current, newBatch].sort()));
        setImportBatch(newBatch);
      }
    } finally {
      setImporting(false);
    }
  }

  const previewHtml = htmlBody.replaceAll(
    "{{unsubscribe_url}}",
    "https://examsaverapp.com/unsubscribe?token=preview"
  );

  return (
    <div className="grid grid-cols-1 xl:grid-cols-[minmax(0,1.6fr)_minmax(320px,0.9fr)] gap-5">
      {showEmailPreview && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
          onClick={() => setShowEmailPreview(false)}
        >
          <div
            className="flex max-h-[90vh] w-full max-w-2xl flex-col overflow-hidden rounded-2xl bg-white shadow-xl"
            onClick={(event) => event.stopPropagation()}
          >
            <div className="flex items-start justify-between gap-4 border-b border-gray-100 bg-gray-50 px-5 py-4">
              <div className="min-w-0">
                <p className="text-xs font-semibold uppercase tracking-[0.16em] text-primary">Inbox preview</p>
                <p className="text-xs uppercase tracking-wide text-gray-400 mt-2">From</p>
                <p className="truncate text-sm text-gray-600 mb-2">
                  {fromName.trim() || <span className="text-gray-400">(default sender)</span>}
                </p>
                <p className="text-xs uppercase tracking-wide text-gray-400">Subject</p>
                <p className="truncate font-semibold text-gray-900">
                  {subject.trim() || <span className="text-gray-400">(no subject)</span>}
                </p>
              </div>
              <button
                type="button"
                onClick={() => setShowEmailPreview(false)}
                className="btn-ghost -mr-2 inline-flex h-8 w-8 items-center justify-center p-0"
                aria-label="Close preview"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            <iframe
              title="Email preview"
              sandbox=""
              srcDoc={previewHtml}
              className="min-h-[520px] w-full flex-1 bg-[#f1f4fb]"
            />
            <p className="border-t border-gray-100 px-5 py-2.5 text-xs text-gray-400">
              Rendered from your HTML. The <code>{"{{unsubscribe_url}}"}</code> link is a demo placeholder;
              each recipient gets a unique unsubscribe URL when sent.
            </p>
          </div>
        </div>
      )}
      <div className="card space-y-6">
        <div className="flex items-start justify-between gap-4">
          <div>
            <h3 className="text-lg font-semibold text-gray-900">Compose Campaign</h3>
            <p className="text-sm text-gray-500 mt-1">
              Write the email, preview the audience size, then send it live.
            </p>
          </div>
          <Badge variant="info">Resend</Badge>
        </div>

        <section className="rounded-2xl border border-primary/10 bg-gradient-to-br from-primary/[0.06] via-white to-teal-50/70 p-4">
          <div className="flex items-start gap-3">
            <div className="flex h-9 w-9 flex-none items-center justify-center rounded-xl bg-primary text-white shadow-sm">
              <LayoutTemplate className="h-4 w-4" />
            </div>
            <div>
              <h4 className="text-sm font-semibold text-gray-900">Start with a polished template</h4>
              <p className="mt-0.5 text-xs leading-5 text-gray-500">
                Built for Gmail and Outlook, with a mobile-friendly layout and unsubscribe link already included.
              </p>
            </div>
          </div>
          <div className="mt-4 grid gap-2 sm:grid-cols-3">
            {CAMPAIGN_TEMPLATES.map((template) => {
              const selected = selectedTemplateId === template.id;
              return (
                <button
                  key={template.id}
                  type="button"
                  onClick={() => applyTemplate(template.id)}
                  className={cn(
                    "rounded-xl border p-3 text-left transition-all",
                    selected
                      ? "border-primary bg-white shadow-sm ring-1 ring-primary/15"
                      : "border-white/80 bg-white/70 hover:border-primary/30 hover:bg-white"
                  )}
                >
                  <span className="flex items-center justify-between gap-2 text-sm font-semibold text-gray-900">
                    {template.name}
                    {selected && <Sparkles className="h-3.5 w-3.5 text-primary" />}
                  </span>
                  <span className="mt-1 block text-xs leading-4 text-gray-500">{template.description}</span>
                </button>
              );
            })}
          </div>
        </section>

        <section className="rounded-2xl border border-violet-100 bg-violet-50/60 p-4">
          <div className="flex items-start gap-3">
            <div className="flex h-9 w-9 flex-none items-center justify-center rounded-xl bg-violet-600 text-white shadow-sm">
              <Sparkles className="h-4 w-4" />
            </div>
            <div>
              <h4 className="text-sm font-semibold text-gray-900">Describe it — AI writes the campaign</h4>
              <p className="mt-0.5 text-xs leading-5 text-gray-500">
                Tell it the goal, message, tone, and call to action. It writes the copy into the same approved ExamSaver design.
              </p>
            </div>
          </div>
          <textarea
            value={aiBrief}
            onChange={(event) => setAiBrief(event.target.value)}
            rows={3}
            className="input mt-4 min-h-[88px] resize-y bg-white text-sm"
            placeholder="Example: Write a gentle email to students who have not returned in two weeks. Remind them that small study sessions count, keep the tone encouraging, and invite them to take a short quiz today."
          />
          {aiError && <p className="mt-2 text-xs text-red-600">{aiError}</p>}
          <div className="mt-3 flex flex-wrap items-center justify-between gap-3">
            <p className="text-xs text-violet-900/60">You can review, edit, and preview every word before sending.</p>
            <button
              type="button"
              onClick={createAiDraft}
              disabled={aiWriting || aiBrief.trim().length < 12}
              className="inline-flex items-center gap-2 rounded-lg bg-violet-600 px-3 py-2 text-xs font-semibold text-white shadow-sm transition-colors hover:bg-violet-700 disabled:cursor-not-allowed disabled:opacity-60"
            >
              {aiWriting ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Sparkles className="h-3.5 w-3.5" />}
              {aiWriting ? "Writing campaign…" : "Create campaign"}
            </button>
          </div>
        </section>

        <div className="grid grid-cols-1 gap-4">
          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Sender name</label>
            <input
              type="text"
              value={fromName}
              onChange={(event) => setFromName(event.target.value)}
              className="input"
              placeholder="ExamSaver"
              maxLength={60}
            />
            <p className="text-xs text-gray-400 mt-1">
              The name recipients see in their inbox. Leave blank to use the default sender.
              A personal name (&ldquo;Tomi from ExamSaver&rdquo;) usually gets opened more than a
              company name — the sending address never changes.
            </p>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Subject</label>
            <input
              type="text"
              value={subject}
              onChange={(event) => setSubject(event.target.value)}
              className="input"
              placeholder="MedQuiz is now ExamSaver"
              maxLength={150}
            />
          </div>

          <div>
            <div className="mb-1.5 flex items-center justify-between gap-3">
              <label className="block text-sm font-medium text-gray-700">Email body (HTML)</label>
              <span className="text-xs text-gray-400">Template is fully editable</span>
            </div>
            <textarea
              value={htmlBody}
              onChange={(event) => setHtmlBody(event.target.value)}
              className="input min-h-[220px] resize-y font-mono text-xs"
            />
            <p className="text-xs text-gray-400 mt-1">
              Must include an <code>{"{{unsubscribe_url}}"}</code> link — the backend rejects sends without one.
            </p>
          </div>
        </div>

        {formError && (
          <div className="rounded-2xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">
            {formError}
          </div>
        )}

        <div className="flex flex-wrap gap-3">
          <button
            type="button"
            onClick={() => setShowEmailPreview(true)}
            disabled={!htmlBody.trim()}
            className="btn-ghost inline-flex items-center gap-2"
          >
            <Mail className="w-4 h-4" />
            Preview email
          </button>
          <button
            type="button"
            onClick={() => submitCampaign(true)}
            disabled={activeAction !== null}
            className="btn-ghost inline-flex items-center gap-2"
          >
            {activeAction === "preview" ? (
              <Loader2 className="w-4 h-4 animate-spin" />
            ) : (
              <Eye className="w-4 h-4" />
            )}
            Preview audience
          </button>
          <button
            type="button"
            onClick={() => submitCampaign(false)}
            disabled={activeAction !== null}
            className="btn-primary inline-flex items-center gap-2"
          >
            {activeAction === "send" ? (
              <Loader2 className="w-4 h-4 animate-spin" />
            ) : (
              <Send className="w-4 h-4" />
            )}
            Send campaign
          </button>
        </div>
      </div>

      <div className="space-y-5">
        <div className="card space-y-5">
          <div>
            <h3 className="text-lg font-semibold text-gray-900">Audience</h3>
            <p className="text-sm text-gray-500 mt-1">
              Combine existing app users with an imported list, or use either alone.
            </p>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Send to specific people only
            </label>
            <textarea
              value={specificEmails}
              onChange={(event) => setSpecificEmails(event.target.value)}
              rows={2}
              className="input font-mono text-xs"
              placeholder="tomi@examsaverapp.com, someone@gmail.com"
            />
            <p className="text-xs text-gray-400 mt-1">
              Commas, spaces, or new lines. Addresses must already be contacts — anything
              unrecognised is reported back rather than sent to.
            </p>
          </div>

          {parseRecipientEmails(specificEmails).length > 0 && (
            <div className="rounded-2xl border border-amber-200 bg-amber-50 px-4 py-3 text-sm text-amber-800">
              Targeting <strong>{parseRecipientEmails(specificEmails).length}</strong>{" "}
              {parseRecipientEmails(specificEmails).length === 1 ? "address" : "addresses"} only. The
              filters below are ignored while this box has anything in it.
            </div>
          )}

          <label className="flex items-start gap-3 rounded-2xl border border-gray-200 px-4 py-3 cursor-pointer">
            <input
              type="checkbox"
              checked={includeAppUsers}
              onChange={(event) => setIncludeAppUsers(event.target.checked)}
              className="mt-1 rounded border-gray-300 text-primary focus:ring-primary"
            />
            <span>
              <span className="flex items-center gap-2 text-sm font-medium text-gray-900">
                <Users className="w-4 h-4 text-gray-400" />
                Existing app users
              </span>
              <span className="block text-sm text-gray-500 mt-0.5">
                {formatNumber(data.stats.appUsers)} contacts, filterable below.
              </span>
            </span>
          </label>

          {includeAppUsers && (
            <div className="space-y-4 rounded-2xl border border-gray-100 bg-gray-50/60 px-4 py-4">
              <div>
                <p className="text-sm font-medium text-gray-700 mb-2">Plan status</p>
                <div className="flex flex-wrap gap-2">
                  {PLAN_STATUS_OPTIONS.map((status) => {
                    const active = planStatuses.includes(status);
                    return (
                      <button
                        key={status}
                        type="button"
                        onClick={() => togglePlanStatus(status)}
                        className={cn(
                          "rounded-full border px-3 py-1.5 text-xs transition-colors",
                          active
                            ? "border-primary bg-primary/10 text-primary"
                            : "border-gray-200 text-gray-600 hover:border-gray-300"
                        )}
                      >
                        {status}
                      </button>
                    );
                  })}
                </div>
                <p className="text-xs text-gray-400 mt-2">Leave empty to include every plan status.</p>
              </div>

              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">Country codes</label>
                <input
                  type="text"
                  value={countryInput}
                  onChange={(event) => setCountryInput(event.target.value)}
                  className="input"
                  placeholder="NG, CA"
                />
              </div>

              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">Engagement audience</label>
                <select
                  value={engagementAudience}
                  onChange={(event) => {
                    const nextAudience = event.target.value as EngagementAudience;
                    setEngagementAudience(nextAudience);
                    if (nextAudience !== "all") setMinLastSeenAt("");
                  }}
                  className="input"
                >
                  {ENGAGEMENT_AUDIENCE_OPTIONS.map((option) => (
                    <option key={option.value} value={option.value}>{option.label}</option>
                  ))}
                </select>
                <p className="text-xs text-gray-400 mt-1">
                  {ENGAGEMENT_AUDIENCE_OPTIONS.find((option) => option.value === engagementAudience)?.description}
                </p>
              </div>

              {engagementAudience !== "all" && (
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1.5">
                    Wait period (days)
                  </label>
                  <input
                    type="number"
                    min="1"
                    max="3650"
                    value={inactiveDays}
                    onChange={(event) => setInactiveDays(event.target.value)}
                    className="input"
                  />
                  <p className="text-xs text-gray-400 mt-1">
                    New signups are only included after this many days, so a fresh registration is not
                    emailed prematurely.
                  </p>
                </div>
              )}

              {engagementAudience === "all" && (
                <div>
                  <label className="block text-sm font-medium text-gray-700 mb-1.5">
                    Active since (last seen)
                  </label>
                  <input
                    type="date"
                    value={minLastSeenAt}
                    onChange={(event) => setMinLastSeenAt(event.target.value)}
                    className="input"
                  />
                </div>
              )}
            </div>
          )}

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Import batch</label>
            <select
              value={importBatch}
              onChange={(event) => setImportBatch(event.target.value)}
              className="input"
            >
              <option value="">None</option>
              {importBatches.map((batch) => (
                <option key={batch} value={batch}>
                  {batch}
                </option>
              ))}
            </select>
            <p className="text-xs text-gray-400 mt-1">
              {formatNumber(data.stats.imported)} imported contacts across all batches.
            </p>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Limit</label>
            <input
              type="number"
              min="1"
              max="5000"
              value={limit}
              onChange={(event) => setLimit(event.target.value)}
              className="input"
            />
            <p className="text-xs text-gray-400 mt-1">Capped at 5,000 per send.</p>
          </div>
        </div>

        <div className="overflow-hidden rounded-2xl border border-primary/15 bg-gradient-to-br from-primary-950 via-primary to-primary-700 text-white shadow-sm">
          <div className="flex items-start justify-between gap-4 px-5 pt-5">
            <div className="flex items-start gap-3">
              <div className="flex h-9 w-9 flex-none items-center justify-center rounded-xl bg-white/15">
                <ShieldCheck className="h-5 w-5 text-[#5cf0d2]" />
              </div>
              <div>
                <h3 className="font-semibold">Audience check</h3>
                <p className="mt-0.5 text-xs leading-5 text-white/70">
                  Review the exact rules, then verify the live recipient count before sending.
                </p>
              </div>
            </div>
            {audiencePreviewIsCurrent && (
              <Badge variant="success">Verified</Badge>
            )}
          </div>

          <div className="px-5 py-4">
            <div className="flex flex-wrap gap-2">
              {audienceSummary.length > 0 ? audienceSummary.map((item) => (
                <span key={item} className="rounded-full border border-white/15 bg-white/10 px-2.5 py-1 text-xs text-white/85">
                  {item}
                </span>
              )) : (
                <span className="text-xs text-white/70">Choose an audience above.</span>
              )}
            </div>

            <div className="mt-4 flex items-end justify-between gap-4 rounded-xl bg-black/10 px-4 py-3">
              <div>
                <p className="text-xs text-white/60">{audiencePreviewIsCurrent ? "Eligible recipients" : "Live recipient count"}</p>
                <p className="mt-1 text-2xl font-bold tracking-tight">
                  {audiencePreviewIsCurrent ? formatNumber(audiencePreview?.count ?? 0) : "Not checked"}
                </p>
              </div>
              <button
                type="button"
                onClick={() => submitCampaign(true)}
                disabled={activeAction !== null || audienceSummary.length === 0}
                className="inline-flex items-center gap-2 rounded-lg bg-white px-3 py-2 text-xs font-semibold text-primary shadow-sm transition-colors hover:bg-white/90 disabled:cursor-not-allowed disabled:opacity-60"
              >
                {activeAction === "preview" ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Eye className="h-3.5 w-3.5" />}
                Check audience
              </button>
            </div>
            <p className="mt-3 text-xs leading-5 text-white/60">
              Unsubscribed contacts and banned users are always excluded. Sending rechecks this audience live.
            </p>
          </div>
        </div>

        <div className="card space-y-4">
          <div className="flex items-center gap-2">
            <Upload className="w-4 h-4 text-gray-400" />
            <h3 className="text-lg font-semibold text-gray-900">Import Contacts</h3>
          </div>
          <p className="text-sm text-gray-500 -mt-2">
            Paste emails from an external list (e.g. medquiz.ng) to make them targetable above.
          </p>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Batch label</label>
            <input
              type="text"
              value={importBatchLabel}
              onChange={(event) => setImportBatchLabel(event.target.value)}
              className="input"
              placeholder="medquiz-migration"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Email addresses</label>
            <textarea
              value={importText}
              onChange={(event) => setImportText(event.target.value)}
              className="input min-h-[100px] resize-y font-mono text-xs"
              placeholder="Paste emails, separated by commas or new lines"
            />
            <p className="text-xs text-gray-400 mt-1">
              {formatNumber(parsedImportEmails.length)} addresses after deduplication.
            </p>
          </div>

          {importResult?.error && (
            <div className="rounded-2xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">
              {importResult.error}
            </div>
          )}
          {importResult && !importResult.error && (
            <div className="flex flex-wrap gap-2 text-sm">
              <Badge variant="success">{importResult.inserted ?? 0} added</Badge>
              <Badge variant="default">{importResult.already_existed ?? 0} already existed</Badge>
              {!!importResult.invalid && <Badge variant="warning">{importResult.invalid} invalid</Badge>}
            </div>
          )}

          <button
            type="button"
            onClick={submitImport}
            disabled={importing}
            className="btn-primary inline-flex items-center gap-2"
          >
            {importing ? <Loader2 className="w-4 h-4 animate-spin" /> : <Upload className="w-4 h-4" />}
            Import contacts
          </button>
        </div>

        <div className="card space-y-4">
          <div className="flex items-center gap-2">
            <Info className="w-4 h-4 text-blue-500" />
            <h3 className="text-lg font-semibold text-gray-900">Last Result</h3>
          </div>

          {!result ? (
            <p className="text-sm text-gray-500">
              Run a preview or send to see the target audience size and delivery counts.
            </p>
          ) : result.error ? (
            <div className="rounded-2xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">
              {result.error}
            </div>
          ) : (
            <div className="space-y-3 text-sm text-gray-600">
              <Badge variant={result.dry_run ? "info" : "success"}>
                {result.dry_run ? "Preview only" : "Live send"}
              </Badge>

              <div className="rounded-2xl bg-gray-50 px-4 py-3">
                <p className="text-xs text-gray-400">Target contacts</p>
                <p className="text-xl font-bold text-gray-900 mt-1">
                  {formatNumber(result.target_contacts ?? 0)}
                </p>
              </div>

              {result.unmatched_emails && result.unmatched_emails.length > 0 && (
                <div className="rounded-2xl border border-amber-200 bg-amber-50 px-4 py-3">
                  <p className="text-xs font-medium text-amber-800">
                    Not a contact — will not be emailed
                  </p>
                  <ul className="mt-1.5 space-y-0.5">
                    {result.unmatched_emails.map((email) => (
                      <li key={email} className="font-mono text-xs text-amber-700">{email}</li>
                    ))}
                  </ul>
                </div>
              )}

              {!result.dry_run && (
                <div className="grid grid-cols-2 gap-3">
                  <div className="rounded-2xl bg-green-50 px-4 py-3">
                    <p className="text-xs text-green-700/70">Sent</p>
                    <p className="text-xl font-bold text-green-700 mt-1">
                      {formatNumber(result.emails_sent ?? 0)}
                    </p>
                  </div>
                  <div className="rounded-2xl bg-red-50 px-4 py-3">
                    <p className="text-xs text-red-700/70">Failed</p>
                    <p className="text-xl font-bold text-red-700 mt-1">
                      {formatNumber(result.emails_failed ?? 0)}
                    </p>
                  </div>
                </div>
              )}

              {!result.dry_run && result.errors && result.errors.length > 0 && (
                <div className="rounded-2xl border border-red-200 bg-red-50 px-4 py-3">
                  <p className="text-xs font-medium text-red-700/70 mb-1">Delivery errors</p>
                  <ul className="list-disc space-y-0.5 pl-4 text-sm text-red-700">
                    {result.errors.map((message, index) => (
                      <li key={index}>{message}</li>
                    ))}
                  </ul>
                </div>
              )}
            </div>
          )}
        </div>

        <div className="card space-y-4">
          <h3 className="text-lg font-semibold text-gray-900">Recent Campaigns</h3>
          {data.recentCampaigns.length === 0 ? (
            <p className="text-sm text-gray-500">No campaigns sent yet.</p>
          ) : (
            <div className="space-y-2">
              {data.recentCampaigns.map((campaign) => (
                <div key={campaign.id} className="rounded-2xl border border-gray-200 px-4 py-3">
                  <div className="flex items-start justify-between gap-3">
                    <p className="font-medium text-gray-900 truncate">{campaign.subject}</p>
                    {campaign.status === "sent" ? (
                      <CheckCircle2 className="w-4 h-4 text-green-600 flex-shrink-0" />
                    ) : campaign.status === "failed" ? (
                      <XCircle className="w-4 h-4 text-red-600 flex-shrink-0" />
                    ) : (
                      <Badge variant="default">{campaign.status}</Badge>
                    )}
                  </div>
                  <div className="mt-2 flex flex-wrap gap-3 text-xs text-gray-500">
                    <span>{formatNumber(campaign.target_count)} targeted</span>
                    <span>{formatNumber(campaign.sent_count)} sent</span>
                    <span>{formatNumber(campaign.failed_count)} failed</span>
                    <span>{formatDateTime(campaign.created_at)}</span>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
