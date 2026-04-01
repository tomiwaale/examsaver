import { getCronSecret } from "../_shared/env.ts";
import {
  ChallengeInviteSessionRow,
  sendChallengeInviteNotification,
} from "../_shared/challenge-invite.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient } from "../_shared/supabase.ts";

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
}

function isRetryDue(
  session: ChallengeInviteSessionRow,
  retryIntervalSeconds: number,
): boolean {
  if (session.status !== "pending" || session.seen_at) {
    return false;
  }

  if (session.expires_at && new Date(session.expires_at).getTime() <= Date.now()) {
    return false;
  }

  if (!session.last_notification_attempt_at) {
    return true;
  }

  return Date.now() - new Date(session.last_notification_attempt_at).getTime() >=
    retryIntervalSeconds * 1000;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return emptyResponse(request, { status: 204 });
  }

  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Method not allowed" }, { status: 405 });
  }

  if (!isCronAuthorised(request)) {
    return jsonResponse(request, { error: "Invalid cron secret" }, { status: 401 });
  }

  try {
    const body = await request.json().catch(() => ({}));
    const retryIntervalSeconds = Math.max(30, Number(body.retry_interval_seconds || 60));
    const maxSessions = Math.min(500, Math.max(1, Number(body.max_sessions || 100)));
    const dryRun = Boolean(body.dry_run);

    const supabase = getServiceClient();
    const { data, error } = await supabase
      .from("challenge_sessions")
      .select(
        "id, opponent_id, challenger_id, topic, material_title, question_count, time_per_question, status, seen_at, expires_at, notification_attempts, last_notification_attempt_at",
      )
      .eq("status", "pending")
      .is("seen_at", null)
      .order("created_at", { ascending: true })
      .limit(maxSessions * 3);

    if (error) {
      throw new Error(`Could not load challenge sessions: ${error.message}`);
    }

    const dueSessions = ((data || []) as ChallengeInviteSessionRow[])
      .filter((session) => isRetryDue(session, retryIntervalSeconds))
      .slice(0, maxSessions);

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        retry_interval_seconds: retryIntervalSeconds,
        pending_candidates: (data || []).length,
        due_sessions: dueSessions.length,
        sample: dueSessions.slice(0, 10).map((session) => ({
          session_id: session.id,
          opponent_id: session.opponent_id,
          notification_attempts: session.notification_attempts ?? 0,
          last_notification_attempt_at: session.last_notification_attempt_at,
        })),
      });
    }

    let notificationsSent = 0;
    let notificationsFailed = 0;
    let skipped = 0;

    for (const session of dueSessions) {
      const result = await sendChallengeInviteNotification(supabase, session, {
        recordAttempt: true,
      });

      notificationsSent += Number(result.notifications_sent || 0);
      notificationsFailed += Number(result.notifications_failed || 0);
      if (result.skipped) {
        skipped += 1;
      }
    }

    return jsonResponse(request, {
      ok: true,
      retry_interval_seconds: retryIntervalSeconds,
      sessions_processed: dueSessions.length,
      notifications_sent: notificationsSent,
      notifications_failed: notificationsFailed,
      skipped_sessions: skipped,
    });
  } catch (error) {
    console.error("retry-challenge-notifications failed", error);
    return jsonResponse(
      request,
      { error: error instanceof Error ? error.message : "Unexpected error" },
      { status: 500 },
    );
  }
});
