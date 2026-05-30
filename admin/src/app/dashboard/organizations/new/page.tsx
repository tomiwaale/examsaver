"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import { ArrowLeft, Building2, Loader2 } from "lucide-react";

const ORG_TYPES = [
  { value: "university_association", label: "University Association" },
  { value: "department",             label: "Department" },
  { value: "faculty",                label: "Faculty" },
  { value: "secondary_school",       label: "Secondary School" },
  { value: "tutorial_center",        label: "Tutorial Center" },
  { value: "other",                  label: "Other" },
];

function toSlug(text: string) {
  return text
    .toLowerCase()
    .replace(/[^a-z0-9\s-]/g, "")
    .replace(/\s+/g, "-")
    .replace(/-+/g, "-")
    .slice(0, 40);
}

export default function NewOrganizationPage() {
  const router = useRouter();
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [slugManuallyEdited, setSlugManuallyEdited] = useState(false);

  const [form, setForm] = useState({
    name: "",
    slug: "",
    type: "university_association",
    affiliated_institution: "",
    contact_email: "",
    logo_url: "",
    owner_email: "",
  });

  function handleNameChange(name: string) {
    setForm((f) => ({
      ...f,
      name,
      slug: slugManuallyEdited ? f.slug : toSlug(name),
    }));
  }

  function handleSlugChange(slug: string) {
    setSlugManuallyEdited(true);
    setForm((f) => ({ ...f, slug: toSlug(slug) }));
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setLoading(true);

    try {
      const res = await fetch("/api/admin/organizations", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          name: form.name,
          slug: form.slug,
          type: form.type,
          affiliated_institution: form.affiliated_institution || null,
          contact_email: form.contact_email,
          logo_url: form.logo_url || null,
          owner_email: form.owner_email,
        }),
      });

      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Something went wrong");

      router.push(`/dashboard/organizations/${data.id}`);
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
          href="/dashboard/organizations"
          className="w-9 h-9 flex items-center justify-center rounded-xl bg-gray-100 hover:bg-gray-200 transition-colors"
        >
          <ArrowLeft className="w-4 h-4 text-gray-600" />
        </Link>
        <div>
          <h1 className="text-2xl font-bold text-gray-900">New Organization</h1>
          <p className="text-sm text-gray-500 mt-0.5">Onboard an institution as a competition host</p>
        </div>
      </div>

      <form onSubmit={handleSubmit} className="card p-6 space-y-5">
        {/* Name */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">
            Organization Name <span className="text-red-500">*</span>
          </label>
          <input
            type="text"
            value={form.name}
            onChange={(e) => handleNameChange(e.target.value)}
            placeholder="e.g. UCMSA"
            required
            className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
          />
        </div>

        {/* Slug */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">
            Slug <span className="text-red-500">*</span>
          </label>
          <div className="flex items-center border border-gray-200 rounded-xl overflow-hidden focus-within:ring-2 focus-within:ring-primary/30 focus-within:border-primary">
            <span className="px-3 py-2.5 bg-gray-50 text-sm text-gray-500 border-r border-gray-200 select-none">
              examsaver.app/org/
            </span>
            <input
              type="text"
              value={form.slug}
              onChange={(e) => handleSlugChange(e.target.value)}
              placeholder="ucmsa"
              required
              pattern="^[a-z0-9-]{3,40}$"
              title="3–40 characters: lowercase letters, numbers, hyphens only"
              className="flex-1 px-3 py-2.5 text-sm focus:outline-none bg-white"
            />
          </div>
          <p className="text-xs text-gray-400 mt-1">Lowercase letters, numbers, hyphens. 3–40 chars.</p>
        </div>

        {/* Type */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">
            Organization Type <span className="text-red-500">*</span>
          </label>
          <select
            value={form.type}
            onChange={(e) => setForm((f) => ({ ...f, type: e.target.value }))}
            required
            className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary bg-white"
          >
            {ORG_TYPES.map((t) => (
              <option key={t.value} value={t.value}>{t.label}</option>
            ))}
          </select>
        </div>

        {/* Affiliated institution */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">
            Affiliated Institution
          </label>
          <input
            type="text"
            value={form.affiliated_institution}
            onChange={(e) => setForm((f) => ({ ...f, affiliated_institution: e.target.value }))}
            placeholder="e.g. University of Calabar"
            className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
          />
        </div>

        {/* Contact email */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">
            Contact Email <span className="text-red-500">*</span>
          </label>
          <input
            type="email"
            value={form.contact_email}
            onChange={(e) => setForm((f) => ({ ...f, contact_email: e.target.value }))}
            placeholder="e.g. president@ucmsa.org"
            required
            className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
          />
        </div>

        {/* Logo URL */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">
            Logo URL <span className="text-gray-400 text-xs font-normal">(optional)</span>
          </label>
          <input
            type="url"
            value={form.logo_url}
            onChange={(e) => setForm((f) => ({ ...f, logo_url: e.target.value }))}
            placeholder="https://..."
            className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
          />
        </div>

        {/* Divider */}
        <div className="border-t border-gray-100 pt-4">
          <div className="flex items-center gap-2 mb-4">
            <div className="w-6 h-6 bg-primary/10 rounded-lg flex items-center justify-center">
              <Building2 className="w-3.5 h-3.5 text-primary" />
            </div>
            <p className="text-sm font-semibold text-gray-700">Initial Owner</p>
          </div>

          {/* Owner email */}
          <div>
            <label className="block text-sm font-medium text-gray-700 mb-1.5">
              Owner Email <span className="text-red-500">*</span>
            </label>
            <input
              type="email"
              value={form.owner_email}
              onChange={(e) => setForm((f) => ({ ...f, owner_email: e.target.value }))}
              placeholder="e.g. president@ucmsa.org"
              required
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
            />
            <p className="text-xs text-gray-400 mt-1">
              If this person already has an ExamSaver account they will be linked immediately.
              Otherwise they will receive an invite email to set up their account.
            </p>
          </div>
        </div>

        {error && (
          <div className="bg-red-50 border border-red-100 text-red-700 text-sm rounded-xl px-4 py-3">
            {error}
          </div>
        )}

        <div className="flex items-center justify-end gap-3 pt-2">
          <Link
            href="/dashboard/organizations"
            className="px-4 py-2 text-sm font-medium text-gray-600 hover:text-gray-900 transition-colors"
          >
            Cancel
          </Link>
          <button
            type="submit"
            disabled={loading}
            className="inline-flex items-center gap-2 bg-primary text-white px-5 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-50"
          >
            {loading && <Loader2 className="w-4 h-4 animate-spin" />}
            Create Organization
          </button>
        </div>
      </form>
    </div>
  );
}
