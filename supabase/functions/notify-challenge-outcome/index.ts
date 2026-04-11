/**
 * notify-challenge-outcome
 *
 * Sends a push notification to the challenger when their pending challenge
 * session transitions to "active", "expired", or "declined".
 *
 * Called by a Postgres trigger (via pg_net) — not directly by the Flutter app.
 * Auth: x-cron-secret header (same secret used by send-morning-greeting).
 */

import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import {
  challengeAcceptedCopy,
  challengeDeclinedCopy,
  challengeExpiredCopy,
} from "../_shared/notification-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

type NotificationPreferences = {
  push_enabled?: boolean;
};

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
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

  const body = await request.json().catch(() => ({}));
  const sessionId = typeof body.session_id === "string" ? body.session_id.trim() : "";
  if (!sessionId) {
    return jsonResponse(request, { error: "`session_id` is required" }, { status: 400 });
  }

  const supabase = getServiceClient();

  // Load the session
  const { data: sessionData, error: sessionError } = await supabase
    .from("challenge_sessions")
    .select("id, challenger_id, opponent_id, status, topic, material_title")
    .eq("id", sessionId)
    .maybeSingle();

  if (sessionError) {
    return jsonResponse(request, { error: sessionError.message }, { status: 500 });
  }
  if (!sessionData) {
    return jsonResponse(request, { error: "Session not found" }, { status: 404 });
  }

  const outcome = sessionData.status as string;
  if (outcome !== "active" && outcome !== "expired" && outcome !== "declined") {
    return jsonResponse(request, {
      ok: true,
      skipped: true,
      reason: `status_is_${outcome}`,
    });
  }

  // Load challenger preferences + opponent name + challenger tokens in parallel
  const [challengerResult, opponentResult, tokenResult] = await Promise.all([
    supabase
      .from("profiles")
      .select("notification_preferences")
      .eq("id", sessionData.challenger_id)
      .single(),
    supabase
      .from("profiles")
      .select("display_name")
      .eq("id", sessionData.opponent_id)
      .single(),
    supabase
      .from("device_tokens")
      .select("token")
      .eq("user_id", sessionData.challenger_id),
  ]);

  if (challengerResult.error) {
    return jsonResponse(request, { error: challengerResult.error.message }, { status: 500 });
  }

  const pushEnabled =
    (challengerResult.data?.notification_preferences as NotificationPreferences | null)
      ?.push_enabled ?? true;

  if (!pushEnabled) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "push_disabled" });
  }

  const tokens = ((tokenResult.data ?? []) as { token: string }[]).map((r) => r.token);
  if (tokens.length === 0) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "no_tokens" });
  }

  const opponentName = (opponentResult.data?.display_name as string | null) ?? "Your opponent";
  const topic = (sessionData.topic as string | null) ??
    (sessionData.material_title as string | null) ??
    "the quiz";

  const copy = outcome === "active"
    ? challengeAcceptedCopy(opponentName, topic)
    : outcome === "declined"
    ? challengeDeclinedCopy(opponentName, topic)
    : challengeExpiredCopy(opponentName, topic);

  const results = await sendPushBatch(tokens, {
    title: copy.title,
    body: copy.body,
    data: {
      type: "challenge_outcome",
      outcome,
      session_id: sessionId,
      route: outcome === "active" ? `/challenge/live/${sessionId}` : "/home",
    },
  });

  // Prune stale tokens
  const staleTokens = results.filter(isStaleTokenResult).map((r) => r.token);
  if (staleTokens.length > 0) {
    const { error } = await supabase.from("device_tokens").delete().in("token", staleTokens);
    if (error) console.warn("Failed to prune stale tokens:", error.message);
  }

  return jsonResponse(request, {
    ok: true,
    outcome,
    notifications_sent: results.filter((r) => r.ok).length,
    notifications_failed: results.filter((r) => !r.ok).length,
    stale_tokens_pruned: staleTokens.length,
  });
});
