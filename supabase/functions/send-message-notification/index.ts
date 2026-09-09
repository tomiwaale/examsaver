import { sendPushBatch, isStaleTokenResult } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient } from "../_shared/supabase.ts";

// Pushes the latest message in a conversation to the *other* participant.
// The client calls this right after inserting, so the body is read back from
// the database rather than trusted from the request.
Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return emptyResponse(request, { status: 204 });
  }
  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Method not allowed" }, { status: 405 });
  }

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

  const senderId = authData.user.id;

  const body = await request.json().catch(() => ({}));
  const conversationId = typeof body.conversation_id === "string"
    ? body.conversation_id.trim()
    : "";
  if (!conversationId) {
    return jsonResponse(request, { error: "`conversation_id` is required" }, {
      status: 400,
    });
  }

  // Load the conversation and confirm the caller is in it.
  const { data: conversation } = await supabase
    .from("conversations")
    .select("id, user_a, user_b, last_message_text, last_sender_id")
    .eq("id", conversationId)
    .single();

  if (!conversation) {
    return jsonResponse(request, { error: "Conversation not found" }, { status: 404 });
  }
  if (conversation.user_a !== senderId && conversation.user_b !== senderId) {
    return jsonResponse(request, { error: "Not a participant" }, { status: 403 });
  }
  // Only notify for a message the caller actually sent.
  if (conversation.last_sender_id !== senderId) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "not_sender" });
  }

  const recipientId = conversation.user_a === senderId
    ? conversation.user_b
    : conversation.user_a;

  const { data: senderProfile } = await supabase
    .from("profiles")
    .select("display_name, username")
    .eq("id", senderId)
    .single();

  const senderName = (senderProfile?.username as string | null)
    ? `@${senderProfile!.username}`
    : ((senderProfile?.display_name as string | null) ?? "Someone");

  const { data: recipientProfile } = await supabase
    .from("profiles")
    .select("notification_preferences")
    .eq("id", recipientId)
    .single();

  const notifPrefs = recipientProfile?.notification_preferences as {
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
    .eq("user_id", recipientId);

  const tokens = ((tokenRows ?? []) as { token: string }[]).map((r) => r.token);
  if (tokens.length === 0) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "no_tokens" });
  }

  const preview = ((conversation.last_message_text as string | null) ?? "")
    .slice(0, 140);

  const results = await sendPushBatch(tokens, {
    title: senderName,
    body: preview.length > 0 ? preview : "Sent you a message",
    data: {
      type: "direct_message",
      conversation_id: conversationId,
      sender_id: senderId,
      route: `/messages/${conversationId}?name=${encodeURIComponent(senderName)}`,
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
