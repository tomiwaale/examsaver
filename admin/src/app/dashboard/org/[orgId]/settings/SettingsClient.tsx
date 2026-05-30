"use client";

import { useState } from "react";
import { useParams, useRouter } from "next/navigation";
import { Loader2, Check, Building2, Mail } from "lucide-react";

export interface SettingsInitial {
  slug: string;
  name: string;
  contact_email: string;
  contact_person: string;
  affiliated_institution: string;
  description: string;
  logo_url: string;
}

export default function SettingsClient({ initial }: { initial: SettingsInitial }) {
  const params = useParams<{ orgId: string }>();
  const router = useRouter();

  const [form, setForm] = useState({
    name: initial.name,
    contact_email: initial.contact_email,
    contact_person: initial.contact_person,
    affiliated_institution: initial.affiliated_institution,
    description: initial.description,
    logo_url: initial.logo_url,
  });
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSave(e: React.FormEvent) {
    e.preventDefault();
    setSaving(true);
    setSaved(false);
    setError(null);

    try {
      const res = await fetch(`/api/org/${params.orgId}/settings`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(form),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Failed to save");
      setSaved(true);
      router.refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to save");
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="max-w-2xl space-y-6">
      <div>
        <h1 className="text-2xl font-bold text-gray-900">Settings</h1>
        <p className="text-sm text-gray-500 mt-1">Manage your organisation profile</p>
      </div>

      <form onSubmit={handleSave} className="space-y-6">
        {/* Profile section */}
        <div className="card p-6 space-y-5">
          <div className="flex items-center gap-2 pb-1 border-b border-gray-100">
            <Building2 className="w-4 h-4 text-primary" />
            <h2 className="text-sm font-semibold text-gray-700">Organisation profile</h2>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Organisation name <span className="text-red-500">*</span>
            </label>
            <input
              type="text"
              value={form.name}
              onChange={(e) => setForm((f) => ({ ...f, name: e.target.value }))}
              required
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Slug</label>
            <div className="flex items-center border border-gray-100 rounded-xl overflow-hidden bg-gray-50">
              <span className="px-3 py-2.5 text-sm text-gray-400 border-r border-gray-100 select-none">
                examsaver.app/org/
              </span>
              <span className="px-3 py-2.5 text-sm text-gray-500 font-mono">{initial.slug}</span>
            </div>
            <p className="text-xs text-gray-400 mt-1">Slug cannot be changed after registration.</p>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Affiliated institution
            </label>
            <input
              type="text"
              value={form.affiliated_institution}
              onChange={(e) => setForm((f) => ({ ...f, affiliated_institution: e.target.value }))}
              placeholder="e.g. University of Calabar"
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Logo URL <span className="text-gray-400 text-xs font-normal">(optional)</span>
            </label>
            <div className="flex items-center gap-3">
              {form.logo_url && (
                // eslint-disable-next-line @next/next/no-img-element
                <img
                  src={form.logo_url}
                  alt="Logo preview"
                  className="w-10 h-10 rounded-xl object-cover flex-shrink-0 border border-gray-100"
                />
              )}
              <input
                type="url"
                value={form.logo_url}
                onChange={(e) => setForm((f) => ({ ...f, logo_url: e.target.value }))}
                placeholder="https://..."
                className="flex-1 border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
              />
            </div>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Description</label>
            <textarea
              value={form.description}
              onChange={(e) => setForm((f) => ({ ...f, description: e.target.value }))}
              rows={3}
              maxLength={500}
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary resize-none"
            />
            <p className="text-xs text-gray-400 mt-1 text-right">{form.description.length}/500</p>
          </div>
        </div>

        {/* Contact section */}
        <div className="card p-6 space-y-5">
          <div className="flex items-center gap-2 pb-1 border-b border-gray-100">
            <Mail className="w-4 h-4 text-primary" />
            <h2 className="text-sm font-semibold text-gray-700">Contact information</h2>
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">Contact person</label>
            <input
              type="text"
              value={form.contact_person}
              onChange={(e) => setForm((f) => ({ ...f, contact_person: e.target.value }))}
              placeholder="e.g. Dr. Adaeze Okonkwo (President)"
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
          </div>

          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Contact email <span className="text-red-500">*</span>
            </label>
            <input
              type="email"
              value={form.contact_email}
              onChange={(e) => setForm((f) => ({ ...f, contact_email: e.target.value }))}
              required
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
          </div>
        </div>

        {error && (
          <div className="bg-red-50 border border-red-100 text-red-700 text-sm rounded-xl px-4 py-3">
            {error}
          </div>
        )}

        <div className="flex items-center justify-end gap-3">
          {saved && (
            <span className="flex items-center gap-1.5 text-sm text-green-600">
              <Check className="w-4 h-4" /> Saved
            </span>
          )}
          <button
            type="submit"
            disabled={saving}
            className="inline-flex items-center gap-2 bg-primary text-white px-5 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-50"
          >
            {saving && <Loader2 className="w-4 h-4 animate-spin" />}
            Save changes
          </button>
        </div>
      </form>
    </div>
  );
}
