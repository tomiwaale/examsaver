"use client";

import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { useRouter } from "next/navigation";

// ── Sign-in panel ─────────────────────────────────────────────────────────────

export function SignInPanel() {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(false);

  async function handleSignIn(e: React.FormEvent) {
    e.preventDefault();
    setError("");
    setLoading(true);
    const supabase = createClient();
    const { error: authError } = await supabase.auth.signInWithPassword({ email, password });
    if (authError) {
      setError("Incorrect email or password. Please try again.");
      setLoading(false);
      return;
    }
    router.refresh();
  }

  return (
    <div className="space-y-6">
      <div className="flex gap-4 bg-blue-50 border border-blue-200 rounded-xl p-5">
        <span className="text-xl leading-none mt-0.5">🔐</span>
        <p className="text-sm text-blue-700">
          Sign in with your ExamSaver account to confirm your identity before deleting.
        </p>
      </div>

      <form onSubmit={handleSignIn} className="space-y-4">
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">Email address</label>
          <input
            type="email"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            required
            autoComplete="email"
            placeholder="you@example.com"
            className="w-full border border-gray-300 rounded-xl px-4 py-3 text-sm focus:outline-none focus:ring-2 focus:ring-[#2D3186] focus:border-transparent"
          />
        </div>
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1.5">Password</label>
          <input
            type="password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            required
            autoComplete="current-password"
            placeholder="••••••••"
            className="w-full border border-gray-300 rounded-xl px-4 py-3 text-sm focus:outline-none focus:ring-2 focus:ring-[#2D3186] focus:border-transparent"
          />
        </div>

        {error && (
          <div className="bg-red-50 border border-red-200 text-red-700 text-sm rounded-xl px-4 py-3">
            {error}
          </div>
        )}

        <button
          type="submit"
          disabled={loading}
          className="w-full bg-[#2D3186] hover:bg-[#232670] disabled:opacity-60 text-white font-medium py-3 rounded-xl transition-colors text-sm"
        >
          {loading ? "Signing in…" : "Sign in to continue"}
        </button>
      </form>
    </div>
  );
}

// ── Delete panel ──────────────────────────────────────────────────────────────

export function DeleteAccountPanel({ email }: { email: string }) {
  const [confirmed, setConfirmed] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);

  async function handleDelete() {
    setError("");
    setLoading(true);
    const res = await fetch("/api/delete-account", { method: "POST" });
    if (!res.ok) {
      const body = await res.json().catch(() => ({}));
      setError(body.error ?? "Something went wrong. Please try again.");
      setLoading(false);
      return;
    }
    setDone(true);
  }

  if (done) {
    return (
      <div className="text-center py-8 space-y-4">
        <div className="text-5xl">✅</div>
        <h3 className="text-xl font-bold text-gray-800">Account deleted</h3>
        <p className="text-gray-500 text-sm">
          Your ExamSaver account and all associated data have been permanently removed.
        </p>
      </div>
    );
  }

  return (
    <div className="space-y-6">
      <div className="flex gap-4 bg-amber-50 border border-amber-200 rounded-xl p-5">
        <span className="text-xl leading-none mt-0.5">👤</span>
        <div>
          <p className="text-sm font-medium text-amber-800">Signed in as</p>
          <p className="text-sm text-amber-700 font-mono mt-0.5">{email}</p>
        </div>
      </div>

      <div className="flex gap-4 bg-red-50 border border-red-200 rounded-xl p-5">
        <span className="text-xl leading-none mt-0.5">⚠️</span>
        <p className="text-sm text-red-700">
          <strong>This cannot be undone.</strong> Your profile, quiz history, streaks, flashcards,
          and subscription records will be permanently deleted.
        </p>
      </div>

      <label className="flex items-start gap-3 cursor-pointer select-none">
        <input
          type="checkbox"
          checked={confirmed}
          onChange={(e) => setConfirmed(e.target.checked)}
          className="mt-0.5 h-4 w-4 rounded border-gray-300 text-red-600 focus:ring-red-500"
        />
        <span className="text-sm text-gray-700">
          I understand this is permanent and I want to delete my account.
        </span>
      </label>

      {error && (
        <div className="bg-red-50 border border-red-200 text-red-700 text-sm rounded-xl px-4 py-3">
          {error}
        </div>
      )}

      <button
        onClick={handleDelete}
        disabled={!confirmed || loading}
        className="w-full bg-red-600 hover:bg-red-700 disabled:opacity-40 disabled:cursor-not-allowed text-white font-semibold py-3 rounded-xl transition-colors text-sm"
      >
        {loading ? "Deleting account…" : "Permanently delete my account"}
      </button>
    </div>
  );
}
