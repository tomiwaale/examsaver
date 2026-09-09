/**
 * send-referral-reward
 *
 * Tells a referrer that a friend they invited has qualified and that premium
 * days have landed on their account.
 *
 * Called by qualify_referral() via public.call_edge_function() (migration 091)
 * — not directly by the Flutter app. Auth: x-cron-secret header, same as
 * notify-challenge-outcome.
 */

import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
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
  const referrerId = typeof body.referrer_id === "string" ? body.referrer_id.trim() : "";
  const refereeId = typeof body.referee_id === "string" ? body.referee_id.trim() : "";
  const days = Number.isFinite(body.days) ? Number(body.days) : 0;

  if (!referrerId) {
    return jsonResponse(request, { error: "`referrer_id` is required" }, { status: 400 });
  }

  const supabase = getServiceClient();

  // Who joined. Only the first name is used — the referrer knows who they
  // invited, and a full name here reads like an ad.
  let friendName = "A friend";
  if (refereeId) {
    const { data: referee } = await supabase
      .from("profiles")
      .select("display_name")
      .eq("id", refereeId)
      .single();
    const displayName = (referee?.display_name as string | null)?.trim();
    if (displayName) friendName = displayName.split(/\s+/)[0];
  }

  const { data: referrer } = await supabase
    .from("profiles")
    .select("notification_preferences")
    .eq("id", referrerId)
    .single();

  // No friend_activity gate here, unlike send-follow-notification: this is a
  // change to the user's own account balance, not social chatter. Only a
  // blanket push opt-out silences it.
  const prefs = referrer?.notification_preferences as NotificationPreferences | null;
  if (!(prefs?.push_enabled ?? true)) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "push_disabled" });
  }

  const { data: tokenRows } = await supabase
    .from("device_tokens")
    .select("token")
    .eq("user_id", referrerId);

  const tokens = ((tokenRows ?? []) as { token: string }[]).map((r) => r.token);
  if (tokens.length === 0) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "no_tokens" });
  }

  const dayLabel = days === 1 ? "1 day" : `${days} days`;

  const results = await sendPushBatch(tokens, {
    title: `You earned ${dayLabel} of Premium 🎉`,
    body: `${friendName} joined ExamSaver with your invite code and got started.`,
    data: {
      type: "referral_reward",
      referee_id: refereeId,
      days: String(days),
      route: "/profile/referrals",
    },
  });

  const staleTokens = results.filter(isStaleTokenResult).map((r) => r.token);
  if (staleTokens.length > 0) {
    await supabase.from("device_tokens").delete().in("token", staleTokens);
  }

  return jsonResponse(request, {
    ok: true,
    notifications_sent: results.filter((r) => r.ok).length,
  });
});
