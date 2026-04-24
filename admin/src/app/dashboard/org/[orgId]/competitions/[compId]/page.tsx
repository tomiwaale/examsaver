import { notFound } from "next/navigation";
import { createAdminClient } from "@/lib/supabase/server";
import type { Competition, CompetitionQuestion } from "@/types/database";
import CompetitionEditor from "./CompetitionEditor";

export default async function CompetitionDetailPage({
  params,
}: {
  params: Promise<{ orgId: string; compId: string }>;
}) {
  const { orgId, compId } = await params;
  const supabase = createAdminClient();

  const { data: comp } = await supabase
    .from("competition_summary")
    .select("*")
    .eq("id", compId)
    .eq("org_id", orgId)
    .single();

  if (!comp) notFound();

  const { data: questions } = await supabase
    .from("competition_questions")
    .select("*")
    .eq("competition_id", compId)
    .order("display_order", { ascending: true });

  return (
    <CompetitionEditor
      orgId={orgId}
      competition={comp as Competition}
      initialQuestions={(questions ?? []) as CompetitionQuestion[]}
    />
  );
}
