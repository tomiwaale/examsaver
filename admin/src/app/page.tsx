import type { Metadata } from "next";
import Link from "next/link";

export const metadata: Metadata = {
  title: "ExamSaver — Turn Any Document into Smart Study Tools",
  description:
    "Upload your lecture notes, PDFs, or voice recordings and let AI generate flashcards, quizzes, and summaries instantly. Study smarter, not harder.",
};

const PLAY_STORE_URL = "https://play.google.com/store/apps/details?id=com.examsaverapp.app";

export default function LandingPage() {
  return (
    <div className="min-h-screen bg-white font-sans">
      {/* ── Nav ────────────────────────────────────────────────────────────── */}
      <nav className="bg-[#2D3186] text-white">
        <div className="max-w-6xl mx-auto px-6 py-4 flex items-center justify-between">
          <div className="flex items-center gap-3">
            <div className="w-9 h-9 rounded-xl bg-[#00E5CC] flex items-center justify-center text-[#2D3186] font-bold text-lg select-none">
              E
            </div>
            <span className="text-xl font-bold tracking-tight">ExamSaver</span>
          </div>
          <Link
            href="/login"
            className="text-sm text-white/70 hover:text-white transition-colors"
          >
            Admin Login →
          </Link>
        </div>
      </nav>

      {/* ── Hero ───────────────────────────────────────────────────────────── */}
      <section className="bg-[#2D3186] text-white pb-24 pt-16">
        <div className="max-w-4xl mx-auto px-6 text-center">
          <div className="inline-flex items-center gap-2 bg-white/10 rounded-full px-4 py-1.5 text-sm text-white/80 mb-8">
            <span className="w-2 h-2 rounded-full bg-[#00E5CC] inline-block" />
            AI-Powered Study App
          </div>
          <h1 className="text-4xl sm:text-5xl lg:text-6xl font-bold leading-tight mb-6">
            Turn any document into{" "}
            <span className="text-[#00E5CC]">smart study tools</span>
          </h1>
          <p className="text-lg sm:text-xl text-white/70 max-w-2xl mx-auto mb-10 leading-relaxed">
            Upload your lecture notes, PDFs, textbook pages, or voice recordings.
            ExamSaver instantly generates flashcards, MCQ quizzes, and concise summaries
            — so you study smarter, not harder.
          </p>
          <div className="flex flex-col sm:flex-row items-center justify-center gap-4">
            <a
              href={PLAY_STORE_URL}
              target="_blank"
              rel="noopener noreferrer"
              className="inline-flex items-center gap-3 bg-white text-[#2D3186] font-semibold px-7 py-3.5 rounded-xl hover:bg-gray-100 transition-colors shadow-lg"
            >
              <svg className="w-6 h-6" viewBox="0 0 24 24" fill="currentColor">
                <path d="M3 20.5v-17c0-.83 1-.83 1.5-.5l14 8.5c.5.3.5 1 0 1.3l-14 8.5c-.5.3-1.5.3-1.5-.8z" />
              </svg>
              Download on Google Play
            </a>
            <a
              href="#features"
              className="text-white/70 hover:text-white text-sm underline underline-offset-4 transition-colors"
            >
              See what it does
            </a>
          </div>
        </div>
      </section>

      {/* ── Wave divider ────────────────────────────────────────────────────── */}
      <div className="bg-[#2D3186]">
        <svg viewBox="0 0 1440 60" className="block w-full" preserveAspectRatio="none" height="60">
          <path d="M0,60 C360,0 1080,0 1440,60 L1440,60 L0,60 Z" fill="white" />
        </svg>
      </div>

      {/* ── Features ───────────────────────────────────────────────────────── */}
      <section id="features" className="py-20 bg-white">
        <div className="max-w-6xl mx-auto px-6">
          <div className="text-center mb-14">
            <h2 className="text-3xl sm:text-4xl font-bold text-[#2D3186] mb-4">
              Everything you need to ace your exams
            </h2>
            <p className="text-gray-500 max-w-xl mx-auto">
              One app for all your study needs — from generating content to practising with friends.
            </p>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6">
            {FEATURES.map((f) => (
              <div
                key={f.title}
                className="bg-[#F0F4F8] rounded-2xl p-6 hover:shadow-md transition-shadow"
              >
                <div className="w-11 h-11 rounded-xl bg-[#2D3186] flex items-center justify-center text-2xl mb-4">
                  {f.icon}
                </div>
                <h3 className="text-[#2D3186] font-semibold text-lg mb-2">{f.title}</h3>
                <p className="text-gray-500 text-sm leading-relaxed">{f.description}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* ── How it works ───────────────────────────────────────────────────── */}
      <section className="py-20 bg-[#F0F4F8]">
        <div className="max-w-4xl mx-auto px-6">
          <div className="text-center mb-14">
            <h2 className="text-3xl sm:text-4xl font-bold text-[#2D3186] mb-4">
              From upload to exam-ready in minutes
            </h2>
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-8">
            {STEPS.map((step, i) => (
              <div key={step.title} className="text-center">
                <div className="w-14 h-14 rounded-full bg-[#2D3186] text-white font-bold text-xl flex items-center justify-center mx-auto mb-4">
                  {i + 1}
                </div>
                <h3 className="font-semibold text-[#2D3186] text-lg mb-2">{step.title}</h3>
                <p className="text-gray-500 text-sm leading-relaxed">{step.description}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* ── CTA ────────────────────────────────────────────────────────────── */}
      <section className="py-20 bg-[#2D3186] text-white text-center">
        <div className="max-w-2xl mx-auto px-6">
          <h2 className="text-3xl sm:text-4xl font-bold mb-4">
            Ready to study smarter?
          </h2>
          <p className="text-white/70 mb-8 text-lg">
            Join students using ExamSaver to turn their materials into results.
          </p>
          <a
            href={PLAY_STORE_URL}
            target="_blank"
            rel="noopener noreferrer"
            className="inline-flex items-center gap-3 bg-[#00E5CC] text-[#2D3186] font-bold px-8 py-4 rounded-xl hover:bg-[#00b8a3] transition-colors shadow-lg text-lg"
          >
            <svg className="w-6 h-6" viewBox="0 0 24 24" fill="currentColor">
              <path d="M3 20.5v-17c0-.83 1-.83 1.5-.5l14 8.5c.5.3.5 1 0 1.3l-14 8.5c-.5.3-1.5.3-1.5-.8z" />
            </svg>
            Download Free on Google Play
          </a>
        </div>
      </section>

      {/* ── Footer ─────────────────────────────────────────────────────────── */}
      <footer className="bg-[#1c1f60] text-white/60 py-10">
        <div className="max-w-6xl mx-auto px-6 flex flex-col sm:flex-row items-center justify-between gap-4 text-sm">
          <div className="flex items-center gap-2">
            <div className="w-7 h-7 rounded-lg bg-[#00E5CC] flex items-center justify-center text-[#2D3186] font-bold text-sm select-none">
              E
            </div>
            <span className="font-semibold text-white">ExamSaver</span>
          </div>
          <nav className="flex items-center gap-5">
            <Link href="/privacy" className="hover:text-white transition-colors">
              Privacy Policy
            </Link>
            <Link href="/terms" className="hover:text-white transition-colors">
              Terms of Service
            </Link>
            <a
              href="mailto:support@examsaverapp.com"
              className="hover:text-white transition-colors"
            >
              Contact
            </a>
          </nav>
          <p>© {new Date().getFullYear()} ExamSaver. All rights reserved.</p>
        </div>
      </footer>
    </div>
  );
}

// ── Data ───────────────────────────────────────────────────────────────────────

const FEATURES = [
  {
    icon: "⚡",
    title: "Instant AI Generation",
    description:
      "Upload a PDF, image, or paste text and get flashcards, MCQs, and summaries generated in seconds.",
  },
  {
    icon: "🃏",
    title: "Smart Flashcards",
    description:
      "Spaced-repetition scheduling surfaces the cards you need to review at exactly the right time.",
  },
  {
    icon: "📝",
    title: "MCQ Practice",
    description:
      "Test yourself with auto-generated multiple-choice questions. Track scores and spot weak areas.",
  },
  {
    icon: "🎯",
    title: "Live Challenges",
    description:
      "Challenge friends to real-time quiz battles. Share a code, join a room, and compete.",
  },
  {
    icon: "🏆",
    title: "Competitions",
    description:
      "Organisations can run structured competitions with leaderboards and custom question sets.",
  },
  {
    icon: "🎙️",
    title: "Voice Notes",
    description:
      "Record lectures or thoughts — ExamSaver transcribes and converts them into study material.",
  },
];

const STEPS = [
  {
    title: "Upload your material",
    description:
      "PDFs, images, text pastes, or voice recordings — any format works.",
  },
  {
    title: "AI builds your study set",
    description:
      "Our AI analyses the content and generates flashcards, MCQs, and a concise summary.",
  },
  {
    title: "Practice and track progress",
    description:
      "Study at your own pace, challenge friends, and watch your knowledge grow over time.",
  },
];
