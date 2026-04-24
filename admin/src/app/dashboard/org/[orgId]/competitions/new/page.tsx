"use client";

import { useState } from "react";
import { useRouter, useParams } from "next/navigation";
import Link from "next/link";
import { ArrowLeft, Loader2, Clock, Calendar, Globe, Lock } from "lucide-react";

const DURATION_OPTIONS = [
  { label: "15 minutes", value: 900 },
  { label: "20 minutes", value: 1200 },
  { label: "30 minutes", value: 1800 },
  { label: "45 minutes", value: 2700 },
  { label: "1 hour",     value: 3600 },
  { label: "2 hours",    value: 7200 },
];

export default function NewCompetitionPage() {
  const router = useRouter();
  const { orgId } = useParams<{ orgId: string }>();

  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [form, setForm] = useState({
    title: "",
    description: "",
    banner_url: "",
    starts_at: "",
    ends_at: "",
    duration_seconds: 1800,
    visibility: "invite_only" as "public" | "invite_only",
    eligibility_email_domain: "",
    max_participants: "",
    randomize_questions: true,
    randomize_options: true,
    show_explanations: true,
  });

  function set<K extends keyof typeof form>(key: K, value: typeof form[K]) {
    setForm((f) => ({ ...f, [key]: value }));
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setLoading(true);

    try {
      const res = await fetch(`/api/org/${orgId}/competitions`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          title: form.title,
          description: form.description || null,
          banner_url: form.banner_url || null,
          starts_at: form.starts_at || null,
          ends_at: form.ends_at || null,
          duration_seconds: form.duration_seconds,
          visibility: form.visibility,
          eligibility_email_domain: form.eligibility_email_domain || null,
          max_participants: form.max_participants ? parseInt(form.max_participants) : null,
          randomize_questions: form.randomize_questions,
          randomize_options: form.randomize_options,
          show_explanations: form.show_explanations,
        }),
      });

      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Failed to create competition");

      // Go straight to the editor to add questions
      router.push(`/dashboard/org/${orgId}/competitions/${data.id}`);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Something went wrong");
    } finally {
      setLoading(false);
    }
  }

  return (
    <div className="max-w-2xl space-y-6">
      {/* Header */}
      <div className="flex items-center gap-3">
        <Link
          href={`/dashboard/org/${orgId}/competitions`}
          className="w-9 h-9 flex items-center justify-center rounded-xl bg-gray-100 hover:bg-gray-200 transition-colors"
        >
          <ArrowLeft className="w-4 h-4 text-gray-600" />
        </Link>
        <div>
          <h1 className="text-2xl font-bold text-gray-900">New Competition</h1>
          <p className="text-sm text-gray-500 mt-0.5">Fill in the details — you can add questions after</p>
        </div>
      </div>

      <form onSubmit={handleSubmit} className="space-y-5">
        {/* Basic info card */}
        <div className="card p-6 space-y-4">
          <h2 className="text-sm font-semibold text-gray-700 uppercase tracking-wide">Basic Info</h2>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Title <span className="text-red-500">*</span>
            </label>
            <input
              type="text"
              value={form.title}
              onChange={(e) => set("title", e.target.value)}
              placeholder="e.g. UCMSA Anatomy Quiz Championship 2025"
              required
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Description</label>
            <textarea
              value={form.description}
              onChange={(e) => set("description", e.target.value)}
              placeholder="Prize info, rules, topics covered…"
              rows={3}
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary resize-none"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Banner Image URL</label>
            <input
              type="url"
              value={form.banner_url}
              onChange={(e) => set("banner_url", e.target.value)}
              placeholder="https://..."
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
          </div>
        </div>

        {/* Schedule card */}
        <div className="card p-6 space-y-4">
          <h2 className="text-sm font-semibold text-gray-700 uppercase tracking-wide flex items-center gap-2">
            <Calendar className="w-4 h-4" /> Schedule
          </h2>

          <div className="grid grid-cols-2 gap-4">
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1.5">Start Date & Time</label>
              <input
                type="datetime-local"
                value={form.starts_at}
                onChange={(e) => set("starts_at", e.target.value)}
                className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
              />
            </div>
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1.5">End Date & Time</label>
              <input
                type="datetime-local"
                value={form.ends_at}
                onChange={(e) => set("ends_at", e.target.value)}
                className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
              />
              <p className="text-xs text-gray-400 mt-1">Window during which students can start</p>
            </div>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5 flex items-center gap-1.5">
              <Clock className="w-4 h-4 text-gray-400" /> Time per attempt
            </label>
            <div className="grid grid-cols-3 sm:grid-cols-6 gap-2">
              {DURATION_OPTIONS.map((opt) => (
                <button
                  key={opt.value}
                  type="button"
                  onClick={() => set("duration_seconds", opt.value)}
                  className={`px-3 py-2 rounded-xl text-sm font-medium border transition-all ${
                    form.duration_seconds === opt.value
                      ? "bg-primary text-white border-primary"
                      : "border-gray-200 text-gray-600 hover:border-primary/40"
                  }`}
                >
                  {opt.label}
                </button>
              ))}
            </div>
          </div>
        </div>

        {/* Access card */}
        <div className="card p-6 space-y-4">
          <h2 className="text-sm font-semibold text-gray-700 uppercase tracking-wide">Access</h2>

          <div className="grid grid-cols-2 gap-3">
            {[
              { value: "invite_only", label: "Invite Only", desc: "Students need a code to join", icon: Lock },
              { value: "public",      label: "Public",      desc: "Anyone with the link can join", icon: Globe },
            ].map(({ value, label, desc, icon: Icon }) => (
              <button
                key={value}
                type="button"
                onClick={() => set("visibility", value as "public" | "invite_only")}
                className={`flex items-start gap-3 p-4 rounded-xl border text-left transition-all ${
                  form.visibility === value
                    ? "border-primary bg-primary/5"
                    : "border-gray-200 hover:border-gray-300"
                }`}
              >
                <Icon className={`w-5 h-5 mt-0.5 flex-shrink-0 ${form.visibility === value ? "text-primary" : "text-gray-400"}`} />
                <div>
                  <p className={`text-sm font-semibold ${form.visibility === value ? "text-primary" : "text-gray-700"}`}>{label}</p>
                  <p className="text-xs text-gray-400 mt-0.5">{desc}</p>
                </div>
              </button>
            ))}
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Eligibility — restrict to email domain
              <span className="text-gray-400 text-xs font-normal ml-1">(optional)</span>
            </label>
            <div className="flex items-center border border-gray-200 rounded-xl overflow-hidden focus-within:ring-2 focus-within:ring-primary/30">
              <span className="px-3 py-2.5 bg-gray-50 text-sm text-gray-500 border-r border-gray-200 select-none">@</span>
              <input
                type="text"
                value={form.eligibility_email_domain}
                onChange={(e) => set("eligibility_email_domain", e.target.value)}
                placeholder="unical.edu.ng"
                className="flex-1 px-3 py-2.5 text-sm focus:outline-none"
              />
            </div>
            <p className="text-xs text-gray-400 mt-1">Leave empty to allow any email address</p>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Max Participants
              <span className="text-gray-400 text-xs font-normal ml-1">(optional)</span>
            </label>
            <input
              type="number"
              min="1"
              value={form.max_participants}
              onChange={(e) => set("max_participants", e.target.value)}
              placeholder="e.g. 1000"
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
          </div>
        </div>

        {/* Behaviour card */}
        <div className="card p-6 space-y-3">
          <h2 className="text-sm font-semibold text-gray-700 uppercase tracking-wide">Behaviour</h2>

          {[
            { key: "randomize_questions" as const, label: "Randomize question order",  desc: "Each student gets questions in a different order" },
            { key: "randomize_options"   as const, label: "Randomize answer options",  desc: "Shuffles A/B/C/D per student — prevents cheating via WhatsApp" },
            { key: "show_explanations"   as const, label: "Show explanations after",   desc: "Students can review correct answers and explanations after submitting" },
          ].map(({ key, label, desc }) => (
            <label key={key} className="flex items-start gap-3 cursor-pointer group">
              <div className="mt-0.5">
                <input
                  type="checkbox"
                  checked={form[key]}
                  onChange={(e) => set(key, e.target.checked)}
                  className="w-4 h-4 rounded accent-primary"
                />
              </div>
              <div>
                <p className="text-sm font-medium text-gray-800">{label}</p>
                <p className="text-xs text-gray-400">{desc}</p>
              </div>
            </label>
          ))}
        </div>

        {error && (
          <div className="bg-red-50 border border-red-100 text-red-700 text-sm rounded-xl px-4 py-3">
            {error}
          </div>
        )}

        <div className="flex items-center justify-end gap-3">
          <Link
            href={`/dashboard/org/${orgId}/competitions`}
            className="px-4 py-2.5 text-sm font-medium text-gray-600 hover:text-gray-900 transition-colors"
          >
            Cancel
          </Link>
          <button
            type="submit"
            disabled={loading}
            className="inline-flex items-center gap-2 bg-primary text-white px-6 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-50"
          >
            {loading && <Loader2 className="w-4 h-4 animate-spin" />}
            Create & Add Questions
          </button>
        </div>
      </form>
    </div>
  );
}
