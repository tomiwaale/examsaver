import { NextRequest, NextResponse } from "next/server";
import { assertOrgEditor, getAccessToken } from "@/lib/org-auth";
import type { QuestionDifficulty, QuestionDraft } from "@/types/database";

type GeneratedMcq = {
  question: string;
  options: string[];
  correct_index: number;
  explanation?: string;
  topic?: string;
};

// The generator's difficulty scale (basic/easy/medium/hard) doesn't line up
// with competition_questions' (easy/medium/hard) — "basic" has no equivalent
// there, so it folds into "easy".
const DIFFICULTY_MAP: Record<string, QuestionDifficulty> = {
  basic: "easy",
  easy: "easy",
  medium: "medium",
  hard: "hard",
};

// POST /api/org/[orgId]/competitions/[compId]/questions/generate/run
// Body: { materialId, count, difficulty }
export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> }
) {
  const { orgId } = await params;
  if (!await assertOrgEditor(orgId)) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const accessToken = await getAccessToken();
  if (!accessToken) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const backendUrl = process.env.BACKEND_URL;
  if (!backendUrl) return NextResponse.json({ error: "Backend is not configured" }, { status: 500 });

  const { materialId, count, difficulty } = await req.json();
  if (!materialId) return NextResponse.json({ error: "materialId is required" }, { status: 400 });

  const res = await fetch(`${backendUrl}/api/v1/org/${orgId}/documents/${materialId}/generate-mcqs`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${accessToken}` },
    body: JSON.stringify({ count: count ?? 10, difficulty: difficulty ?? "basic" }),
  });

  const data = await res.json();
  if (!res.ok) return NextResponse.json({ error: data.detail || "Generation failed" }, { status: res.status });

  const mappedDifficulty = DIFFICULTY_MAP[difficulty as string] ?? "medium";
  const drafts: QuestionDraft[] = (data.questions as GeneratedMcq[])
    .filter((q) => Array.isArray(q.options) && q.options.length === 4 && q.options.every((o) => !!o))
    .map((q) => ({
      question_text: q.question,
      options: q.options,
      correct_option: Math.min(Math.max(q.correct_index, 0), 3),
      explanation: q.explanation ?? "",
      topic: q.topic ?? "",
      difficulty: mappedDifficulty,
    }));

  return NextResponse.json({ questions: drafts });
}
