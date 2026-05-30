import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "ExamSaver",
  description: "Turn any document into smart study tools — AI-powered flashcards, quizzes, and summaries.",
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
