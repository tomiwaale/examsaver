import type { Metadata } from "next";
import LandingPageContent from "./_landing";
import "./landing.css";

export const metadata: Metadata = {
  title: "ExamSaver — Turn any document into smart study tools",
  description:
    "Upload your lecture notes, PDFs, textbook pages, or voice recordings. ExamSaver instantly generates flashcards, MCQ quizzes, and concise summaries — so you study smarter, not harder.",
};

export default function Page() {
  return <LandingPageContent />;
}
