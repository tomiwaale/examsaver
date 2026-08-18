import type { Metadata } from "next";
import LandingPageContent from "./_landing";
import "./landing.css";
import { JsonLd } from "@/components/JsonLd";
import { faqJsonLd, pageMetadata, softwareApplicationJsonLd } from "@/lib/seo";
import { FAQ_ITEMS } from "@/lib/landing-content";

export const metadata: Metadata = pageMetadata({
  title: "ExamSaver — Turn any document into smart study tools",
  description:
    "Upload your lecture notes, PDFs, textbook pages, or voice recordings. ExamSaver instantly generates flashcards, MCQ quizzes, and concise summaries — so you study smarter, not harder.",
  path: "/",
  keywords: [
    "AI flashcard generator",
    "quiz generator from PDF",
    "study app",
    "exam prep app",
    "PDF to flashcards",
    "JAMB CBT practice",
    "WAEC practice questions",
    "GCSE revision app",
    "A-Level revision app",
    "SAT prep flashcards",
    "AP exam study guide",
  ],
});

export default function Page() {
  return (
    <>
      <JsonLd data={[softwareApplicationJsonLd(), faqJsonLd(FAQ_ITEMS)]} />
      <LandingPageContent />
    </>
  );
}
