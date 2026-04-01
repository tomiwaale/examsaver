import { isStaleTokenResult, sendPushBatch } from "./fcm.ts";
import type { SupabaseClient } from "./supabase.ts";

type NotificationPreferences = {
  push_enabled?: boolean;
};

type DeviceTokenRow = {
  token: string;
};

export type ChallengeInviteSessionRow = {
  id: string;
  opponent_id: string;
  challenger_id: string;
  topic: string | null;
  material_title: string | null;
  question_count: number;
  time_per_question: number;
  status: string;
  seen_at: string | null;
  expires_at: string | null;
  notification_attempts: number | null;
  last_notification_attempt_at: string | null;
};

type SendChallengeInviteOptions = {
  recordAttempt?: boolean;
};

export async function loadChallengeInviteSession(
  supabase: SupabaseClient,
  sessionId: string,
): Promise<ChallengeInviteSessionRow | null> {
  const { data, error } = await supabase
    .from("challenge_sessions")
    .select(
      "id, opponent_id, challenger_id, topic, material_title, question_count, time_per_question, status, seen_at, expires_at, notification_attempts, last_notification_attempt_at",
    )
    .eq("id", sessionId)
    .maybeSingle();

  if (error) {
    throw new Error(`Could not load challenge session: ${error.message}`);
  }

  return data as ChallengeInviteSessionRow | null;
}

export async function sendChallengeInviteNotification(
  supabase: SupabaseClient,
  session: ChallengeInviteSessionRow,
  options: SendChallengeInviteOptions = {},
) {
  const { recordAttempt = true } = options;

  if (session.status !== "pending") {
    return { ok: true, skipped: true, reason: "not_pending", notifications_sent: 0 };
  }

  if (session.seen_at) {
    return { ok: true, skipped: true, reason: "already_seen", notifications_sent: 0 };
  }

  if (session.expires_at && new Date(session.expires_at).getTime() <= Date.now()) {
    return { ok: true, skipped: true, reason: "expired", notifications_sent: 0 };
  }

  if (recordAttempt) {
    const { error } = await supabase.rpc("record_challenge_notification_attempt", {
      p_session_id: session.id,
    });
    if (error) {
      throw new Error(`Could not record challenge notification attempt: ${error.message}`);
    }
  }

  const [challengerResult, opponentResult, tokenResult] = await Promise.all([
    supabase
      .from("profiles")
      .select("display_name")
      .eq("id", session.challenger_id)
      .single(),
    supabase
      .from("profiles")
      .select("notification_preferences")
      .eq("id", session.opponent_id)
      .single(),
    supabase
      .from("device_tokens")
      .select("token")
      .eq("user_id", session.opponent_id),
  ]);

  if (challengerResult.error) {
    throw new Error(`Could not load challenger profile: ${challengerResult.error.message}`);
  }

  if (opponentResult.error) {
    throw new Error(`Could not load opponent profile: ${opponentResult.error.message}`);
  }

  if (tokenResult.error) {
    throw new Error(`Could not load device tokens: ${tokenResult.error.message}`);
  }

  const pushEnabled =
    (opponentResult.data?.notification_preferences as NotificationPreferences | null)
      ?.push_enabled ?? true;
  if (!pushEnabled) {
    return { ok: true, skipped: true, reason: "push_disabled", notifications_sent: 0 };
  }

  const tokens = ((tokenResult.data ?? []) as DeviceTokenRow[]).map((row) => row.token);
  if (tokens.length == 0) {
    return { ok: true, skipped: true, reason: "no_tokens", notifications_sent: 0 };
  }

  const challengerName = (challengerResult.data?.display_name as string | null) ?? "Someone";
  const topic = session.topic || session.material_title || "a quiz";

  const results = await sendPushBatch(tokens, {
    title: "⚡ Challenge incoming!",
    body: `${challengerName} challenged you to ${session.question_count} questions on "${topic}"`,
    data: {
      type: "challenge_invite",
      session_id: session.id,
      route: `/challenge/invite/${session.id}`,
    },
  });

  const staleTokens = results.filter(isStaleTokenResult).map((result) => result.token);
  if (staleTokens.length > 0) {
    const { error } = await supabase.from("device_tokens").delete().in("token", staleTokens);
    if (error) {
      console.warn("Failed to prune stale challenge-notification tokens", error.message);
    }
  }

  return {
    ok: true,
    notifications_sent: results.filter((result) => result.ok).length,
    notifications_failed: results.filter((result) => !result.ok).length,
    stale_tokens_pruned: staleTokens.length,
  };
}
