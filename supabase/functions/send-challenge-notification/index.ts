import {
  loadChallengeInviteSession,
  sendChallengeInviteNotification,
} from "../_shared/challenge-invite.ts";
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

  const session = await loadChallengeInviteSession(supabase, sessionId);
  if (!session) return jsonResponse(request, { error: "Session not found" }, { status: 404 });
  if (session.challenger_id !== authData.user.id) {
    return jsonResponse(request, { error: "Forbidden" }, { status: 403 });
  }

  const result = await sendChallengeInviteNotification(supabase, session, {
    recordAttempt: true,
  });
  return jsonResponse(request, result);
});
