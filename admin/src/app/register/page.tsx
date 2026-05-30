"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import { BookOpen, Loader2, Building2 } from "lucide-react";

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

export default function RegisterPage() {
  const router = useRouter();
  const [step, setStep] = useState<"form" | "account">("account");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [slugManuallyEdited, setSlugManuallyEdited] = useState(false);

  // Account fields (new users who don't have an ExamSaver account yet)
  const [account, setAccount] = useState({ email: "", password: "", displayName: "" });

  // Org fields
  const [form, setForm] = useState({
    name: "",
    slug: "",
    type: "university_association",
    affiliated_institution: "",
    contact_person: "",
    contact_email: "",
    description: "",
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

  async function handleAccountNext(e: React.FormEvent) {
    e.preventDefault();
    if (!account.email || !account.password || !account.displayName) return;
    setForm((f) => ({ ...f, contact_email: account.email }));
    setStep("form");
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setLoading(true);

    try {
      const res = await fetch("/api/public/register-org", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          account,
          org: {
            name: form.name,
            slug: form.slug,
            type: form.type,
            affiliated_institution: form.affiliated_institution || null,
            contact_person: form.contact_person || null,
            contact_email: form.contact_email,
            description: form.description || null,
          },
        }),
      });

      const data = await res.json();
      if (!res.ok) throw new Error(data.error ?? "Something went wrong");

      router.push(`/pending-review?org=${data.id}&status=pending`);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Something went wrong");
    } finally {
      setLoading(false);
    }
  }

  return (
    <div className="min-h-screen bg-gradient-to-br from-primary-900 via-primary to-primary-600 flex items-center justify-center p-4">
      <div className="w-full max-w-lg">
        {/* Logo */}
        <div className="text-center mb-8">
          <div className="inline-flex items-center justify-center w-16 h-16 bg-white/10 backdrop-blur rounded-2xl mb-4">
            <BookOpen className="w-8 h-8 text-white" />
          </div>
          <h1 className="text-3xl font-bold text-white">Register your institution</h1>
          <p className="text-white/60 mt-1">Host quiz competitions on ExamSaver</p>
        </div>

        {/* Progress indicator */}
        <div className="flex items-center justify-center gap-3 mb-6">
          {["account", "form"].map((s, i) => (
            <div key={s} className="flex items-center gap-3">
              <div className={`w-8 h-8 rounded-full flex items-center justify-center text-sm font-bold transition-colors ${
                step === s ? "bg-white text-primary" :
                (step === "form" && s === "account") ? "bg-white/40 text-white" :
                "bg-white/10 text-white/40"
              }`}>
                {step === "form" && s === "account" ? "✓" : i + 1}
              </div>
              <span className={`text-sm font-medium ${step === s ? "text-white" : "text-white/50"}`}>
                {s === "account" ? "Your account" : "Organisation details"}
              </span>
              {i === 0 && <div className="w-8 h-px bg-white/20" />}
            </div>
          ))}
        </div>

        <div className="bg-white rounded-2xl shadow-2xl p-8">

          {/* Step 1 — account */}
          {step === "account" && (
            <form onSubmit={handleAccountNext} className="space-y-5">
              <div>
                <h2 className="text-lg font-semibold text-gray-900 mb-1">Create your account</h2>
                <p className="text-sm text-gray-500">
                  You&apos;ll use this to manage your organisation&apos;s dashboard.
                </p>
              </div>

              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">
                  Your name <span className="text-red-500">*</span>
                </label>
                <input
                  type="text"
                  value={account.displayName}
                  onChange={(e) => setAccount((a) => ({ ...a, displayName: e.target.value }))}
                  placeholder="e.g. Chukwuemeka Eze"
                  required
                  className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
                />
              </div>

              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">
                  Email address <span className="text-red-500">*</span>
                </label>
                <input
                  type="email"
                  value={account.email}
                  onChange={(e) => setAccount((a) => ({ ...a, email: e.target.value }))}
                  placeholder="you@institution.org"
                  required
                  className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
                />
              </div>

              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">
                  Password <span className="text-red-500">*</span>
                </label>
                <input
                  type="password"
                  value={account.password}
                  onChange={(e) => setAccount((a) => ({ ...a, password: e.target.value }))}
                  placeholder="Min. 8 characters"
                  required
                  minLength={8}
                  className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
                />
              </div>

              <button
                type="submit"
                className="w-full bg-primary text-white py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
              >
                Continue
              </button>

              <p className="text-center text-sm text-gray-500">
                Already have an account?{" "}
                <Link href="/login" className="text-primary font-medium hover:underline">
                  Sign in
                </Link>
              </p>
            </form>
          )}

          {/* Step 2 — org details */}
          {step === "form" && (
            <form onSubmit={handleSubmit} className="space-y-5">
              <div>
                <h2 className="text-lg font-semibold text-gray-900 mb-1 flex items-center gap-2">
                  <Building2 className="w-5 h-5 text-primary" />
                  Organisation details
                </h2>
                <p className="text-sm text-gray-500">
                  Tell us about your institution. We&apos;ll review and approve your application.
                </p>
              </div>

              {/* Org name */}
              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">
                  Organisation name <span className="text-red-500">*</span>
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
                  Organisation type <span className="text-red-500">*</span>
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
                  Affiliated institution <span className="text-red-500">*</span>
                </label>
                <input
                  type="text"
                  value={form.affiliated_institution}
                  onChange={(e) => setForm((f) => ({ ...f, affiliated_institution: e.target.value }))}
                  placeholder="e.g. University of Calabar"
                  required
                  className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
                />
              </div>

              {/* Contact person */}
              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">
                  Contact person <span className="text-red-500">*</span>
                </label>
                <input
                  type="text"
                  value={form.contact_person}
                  onChange={(e) => setForm((f) => ({ ...f, contact_person: e.target.value }))}
                  placeholder="e.g. Dr. Adaeze Okonkwo (President, UCMSA)"
                  required
                  className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
                />
              </div>

              {/* Official contact email */}
              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">
                  Official contact email <span className="text-red-500">*</span>
                </label>
                <input
                  type="email"
                  value={form.contact_email}
                  onChange={(e) => setForm((f) => ({ ...f, contact_email: e.target.value }))}
                  placeholder="e.g. president@ucmsa.org"
                  required
                  className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary"
                />
                <p className="text-xs text-gray-400 mt-1">
                  This is where we&apos;ll send your approval notification.
                </p>
              </div>

              {/* Description */}
              <div>
                <label className="block text-sm font-medium text-gray-700 mb-1.5">
                  Brief description <span className="text-gray-400 font-normal text-xs">(optional)</span>
                </label>
                <textarea
                  value={form.description}
                  onChange={(e) => setForm((f) => ({ ...f, description: e.target.value }))}
                  placeholder="Tell us a bit about your organisation and what you plan to use ExamSaver for…"
                  rows={3}
                  maxLength={500}
                  className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 focus:border-primary resize-none"
                />
                <p className="text-xs text-gray-400 mt-1 text-right">{form.description.length}/500</p>
              </div>

              {error && (
                <div className="bg-red-50 border border-red-100 text-red-700 text-sm rounded-xl px-4 py-3">
                  {error}
                </div>
              )}

              <div className="flex items-center gap-3 pt-2">
                <button
                  type="button"
                  onClick={() => setStep("account")}
                  className="px-4 py-2.5 border border-gray-200 text-gray-700 rounded-xl text-sm font-medium hover:bg-gray-50 transition-colors"
                >
                  Back
                </button>
                <button
                  type="submit"
                  disabled={loading}
                  className="flex-1 inline-flex items-center justify-center gap-2 bg-primary text-white px-5 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors disabled:opacity-50"
                >
                  {loading && <Loader2 className="w-4 h-4 animate-spin" />}
                  Submit application
                </button>
              </div>
            </form>
          )}
        </div>

        <p className="text-center text-white/40 text-xs mt-6">
          By registering you agree to ExamSaver&apos;s Terms of Service and Usage Policy.
        </p>
      </div>
    </div>
  );
}
