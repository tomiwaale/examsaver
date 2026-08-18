import type { Metadata } from "next";
import Link from "next/link";
import { AppIcon } from "@/components/AppIcon";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { SignInPanel, DeleteAccountPanel } from "./DeleteAccountClient";

export const metadata: Metadata = {
  robots: { index: false, follow: false, googleBot: { index: false, follow: false } },
  title: "Delete Account — ExamSaver",
  description: "Permanently delete your ExamSaver account and all associated data.",
};

const SUPPORT_EMAIL = "support@examsaverapp.com";

export default async function DeleteAccountPage() {
  const supabase = await createServerSupabaseClient();
  const { data: { user } } = await supabase.auth.getUser();

  return (
    <div className="min-h-screen bg-[#F0F4F8]">
      {/* Header */}
      <header className="bg-[#2D3186] text-white">
        <div className="max-w-4xl mx-auto px-6 py-8 flex items-center justify-between">
          <div className="flex items-center gap-3">
            <AppIcon size={36} style={{ borderRadius: 10, boxShadow: "0 4px 12px rgba(31,214,176,.35)" }} />
            <span className="text-xl font-bold tracking-tight">
              Exam<span style={{ color: "#5cf0d2" }}>Saver</span>
            </span>
          </div>
          <Link
            href="/privacy"
            className="text-sm text-white/70 hover:text-white underline underline-offset-2 transition-colors"
          >
            Privacy Policy →
          </Link>
        </div>
      </header>

      {/* Hero */}
      <div className="bg-[#2D3186] text-white pb-10">
        <div className="max-w-4xl mx-auto px-6">
          <h1 className="text-3xl sm:text-4xl font-bold mb-3">Delete Your Account</h1>
          <p className="text-white/70 text-sm">
            Permanently remove your ExamSaver account and all associated data.
          </p>
        </div>
      </div>

      {/* Content */}
      <main className="max-w-4xl mx-auto px-6 py-12 space-y-8">

        {/* Interactive card */}
        <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-8 sm:p-10">
          <h2 className="text-xl font-bold text-[#2D3186] mb-6">
            {user ? "Confirm account deletion" : "Sign in to delete your account"}
          </h2>
          {user
            ? <DeleteAccountPanel email={user.email ?? ""} />
            : <SignInPanel />
          }
        </div>

        {/* Email fallback */}
        <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-8 sm:p-10 space-y-4 text-gray-700">
          <h2 className="text-lg font-bold text-[#2D3186]">Can&apos;t sign in?</h2>
          <p className="text-sm">
            If you no longer have access to your account, email us and we will process the deletion
            within <strong>7 business days</strong>. Please include the email address associated with
            your account.
          </p>
          <a
            href={`mailto:${SUPPORT_EMAIL}?subject=Account%20Deletion%20Request&body=Hi%2C%20please%20permanently%20delete%20my%20ExamSaver%20account%20and%20all%20associated%20data.%0A%0ARegistered%20email%3A%20`}
            className="inline-flex items-center gap-2 bg-[#2D3186] text-white px-5 py-3 rounded-xl font-medium text-sm hover:bg-[#232670] transition-colors"
          >
            Email {SUPPORT_EMAIL} →
          </a>
        </div>

        {/* What gets deleted */}
        <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-8 sm:p-10 space-y-4 text-gray-700">
          <h2 className="text-lg font-bold text-[#2D3186]">What gets deleted</h2>
          <ul className="list-disc pl-5 space-y-2 text-sm">
            <li>Profile information (name, email, avatar)</li>
            <li>All quiz sessions, results, and history</li>
            <li>Study streaks and performance statistics</li>
            <li>Flashcard decks and generated content</li>
            <li>Subscription and billing records</li>
            <li>Notification preferences and app settings</li>
            <li>Social connections and leaderboard entries</li>
          </ul>
          <p className="text-xs text-gray-400">
            Anonymised aggregate statistics and legal records may be retained as required by law.
            Backups are purged within 30 days.
          </p>
        </div>

        {/* Footer links */}
        <footer className="text-sm text-gray-400 flex flex-wrap gap-x-4 gap-y-1 pb-4">
          <Link href="/privacy" className="text-[#2D3186] hover:underline">Privacy Policy</Link>
          <Link href="/terms" className="text-[#2D3186] hover:underline">Terms of Service</Link>
          <span className="ml-auto">© {new Date().getFullYear()} ExamSaver. All rights reserved.</span>
        </footer>

      </main>
    </div>
  );
}
