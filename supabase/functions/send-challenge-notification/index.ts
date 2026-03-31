import { sendPushBatch, isStaleTokenResult } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient } from "../_shared/supabase.ts";

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return emptyResponse(request, { status: 204 });
  if (request.method !== "POST") return jsonResponse(request, { error: "Method not allowed" }, { status: 405 });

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

  const body = await request.json().catch(() => ({}));
  const sessionId = typeof body.session_id === "string" ? body.session_id.trim() : "";
  if (!sessionId) return jsonResponse(request, { error: "`session_id` is required" }, { status: 400 });

  // Load session + challenger name
  const { data: session } = await supabase
    .from("challenge_sessions")
    .select("opponent_id, challenger_id, topic, material_title, question_count, time_per_question")
    .eq("id", sessionId)
    .single();

  if (!session) return jsonResponse(request, { error: "Session not found" }, { status: 404 });
  if (session.challenger_id !== authData.user.id) {
    return jsonResponse(request, { error: "Forbidden" }, { status: 403 });
  }

  const { data: challenger } = await supabase
    .from("profiles")
    .select("display_name")
    .eq("id", session.challenger_id)
    .single();

  const challengerName = (challenger?.display_name as string | null) ?? "Someone";
  const topic = session.topic || session.material_title || "a quiz";

  // Check opponent push preferences
  const { data: opponentProfile } = await supabase
    .from("profiles")
    .select("notification_preferences")
    .eq("id", session.opponent_id)
    .single();

  const pushEnabled =
    (opponentProfile?.notification_preferences as { push_enabled?: boolean } | null)?.push_enabled ?? true;
  if (!pushEnabled) return jsonResponse(request, { ok: true, skipped: true });

  const { data: tokenRows } = await supabase
    .from("device_tokens")
    .select("token")
    .eq("user_id", session.opponent_id);

  const tokens = ((tokenRows ?? []) as { token: string }[]).map((r) => r.token);
  if (tokens.length === 0) return jsonResponse(request, { ok: true, skipped: true, reason: "no_tokens" });

  const results = await sendPushBatch(tokens, {
    title: "⚡ Challenge incoming!",
    body: `${challengerName} challenged you to ${session.question_count} questions on "${topic}"`,
    data: {
      type: "challenge_invite",
      session_id: sessionId,
      route: `/challenge/invite/${sessionId}`,
    },
  });

  const staleTokens = results.filter(isStaleTokenResult).map((r) => r.token);
  if (staleTokens.length > 0) {
    await supabase.from("device_tokens").delete().in("token", staleTokens);
  }

  return jsonResponse(request, { ok: true, notifications_sent: results.filter((r) => r.ok).length });
});
