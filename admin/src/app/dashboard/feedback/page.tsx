import { createAdminClient } from "@/lib/supabase/server";
import type { Feedback, FeedbackStats } from "@/types/database";
import FeedbackClient from "./FeedbackClient";

const EMPTY_STATS: FeedbackStats = {
  total: 0,
  new_count: 0,
  in_progress: 0,
  resolved: 0,
  wont_fix: 0,
  last_7_days: 0,
  bugs_open: 0,
};

async function getFeedback() {
  const supabase = createAdminClient();

  const [{ data: rows }, { data: statsRows }] = await Promise.all([
    supabase
      .from("feedback")
      .select("*")
      .order("created_at", { ascending: false })
      .limit(500),
    supabase.rpc("admin_feedback_stats"),
  ]);

  // The RPC returns a single-row table.
  const stats = (Array.isArray(statsRows) ? statsRows[0] : statsRows) as
    | FeedbackStats
    | undefined;

  return {
    feedback: (rows ?? []) as Feedback[],
    stats: stats ?? EMPTY_STATS,
  };
}

export default async function FeedbackPage() {
  const { feedback, stats } = await getFeedback();
  return <FeedbackClient initialFeedback={feedback} stats={stats} />;
}
