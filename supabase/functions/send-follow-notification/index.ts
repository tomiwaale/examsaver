import { sendPushBatch, isStaleTokenResult } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient } from "../_shared/supabase.ts";

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return emptyResponse(request, { status: 204 });
  }
  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Method not allowed" }, { status: 405 });
  }

  // Verify the caller is an authenticated Supabase user.
  const authHeader = request.headers.get("authorization") ?? "";
  const [scheme, token] = authHeader.split(" ");
  if (scheme?.toLowerCase() !== "bearer" || !token) {
    return jsonResponse(request, { error: "Missing bearer token" }, { status: 401 });
  }

  const supabase = getServiceClient();
  const { data: authData, error: authError } = await supabase.auth.getUser(token);
  if (authError || !authData.user) {
    return jsonResponse(request, { error: "Unauthorized" }, { status: 401 });
  }

  const followerId = authData.user.id;

  const body = await request.json().catch(() => ({}));
  const targetUserId = typeof body.target_user_id === "string" ? body.target_user_id.trim() : "";
  if (!targetUserId) {
    return jsonResponse(request, { error: "`target_user_id` is required" }, { status: 400 });
  }

  // Don't notify yourself.
  if (targetUserId === followerId) {
    return jsonResponse(request, { ok: true, skipped: true });
  }

  // Load the follower's display name.
  const { data: followerProfile } = await supabase
    .from("profiles")
    .select("display_name")
    .eq("id", followerId)
    .single();

  const followerName = (followerProfile?.display_name as string | null) ?? "Someone";

  // Load the target user's notification preferences and device tokens.
  const { data: targetProfile } = await supabase
    .from("profiles")
    .select("notification_preferences")
    .eq("id", targetUserId)
    .single();

  const notifPrefs = targetProfile?.notification_preferences as {
    push_enabled?: boolean;
    friend_activity?: boolean;
  } | null;
  const pushEnabled = notifPrefs?.push_enabled ?? true;
  const friendActivity = notifPrefs?.friend_activity ?? true;

  if (!pushEnabled || !friendActivity) {
    return jsonResponse(request, {
      ok: true,
      skipped: true,
      reason: !pushEnabled ? "push_disabled" : "friend_activity_disabled",
    });
  }

  const { data: tokenRows } = await supabase
    .from("device_tokens")
    .select("token")
    .eq("user_id", targetUserId);

  const tokens = ((tokenRows ?? []) as { token: string }[]).map((r) => r.token);
  if (tokens.length === 0) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "no_tokens" });
  }

  const results = await sendPushBatch(tokens, {
    title: "New follower!",
    body: `${followerName} started following you.`,
    data: {
      type: "new_follower",
      follower_id: followerId,
      route: `/social/user/${followerId}`,
    },
  });

  // Prune stale tokens.
  const staleTokens = results.filter(isStaleTokenResult).map((r) => r.token);
  if (staleTokens.length > 0) {
    await supabase.from("device_tokens").delete().in("token", staleTokens);
  }

  return jsonResponse(request, {
    ok: true,
    notifications_sent: results.filter((r) => r.ok).length,
  });
});
