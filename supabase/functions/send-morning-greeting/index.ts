/**
 * send-morning-greeting
 *
 * Sends a daily motivational morning notification to every user who has
 * push_enabled and daily_reminder turned on.
 *
 * Schedule: call this function every morning at 06:00 UTC (07:00 WAT).
 * In the Supabase dashboard → Edge Functions → Schedules, set:
 *   cron: "0 6 * * *"  (registered by migration 115)
 *
 * The function also accepts an optional JSON body:
 *   { "dry_run": true }  — counts recipients without sending
 */

import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { morningGreetingCopy } from "../_shared/notification-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

const BATCH_SIZE = 500; // profiles per DB page
const MAX_USERS = 10_000;

type NotificationPreferences = {
  push_enabled?: boolean;
  daily_reminder?: boolean;
};

type ProfileRow = {
  id: string;
  notification_preferences: NotificationPreferences | null;
};

type DeviceTokenRow = {
  user_id: string;
  token: string;
};

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
}

function wantsNotification(prefs: NotificationPreferences | null): boolean {
  return (prefs?.push_enabled ?? true) && (prefs?.daily_reminder ?? true);
}

async function loadEligibleProfiles(): Promise<ProfileRow[]> {
  const supabase = getServiceClient();
  const results: ProfileRow[] = [];
  let from = 0;

  while (results.length < MAX_USERS) {
    const { data, error } = await supabase
      .from("profiles")
      .select("id, notification_preferences")
      .eq("is_banned", false)
      .range(from, from + BATCH_SIZE - 1);

    if (error) throw new Error(`Failed to load profiles: ${error.message}`);
    if (!data || data.length === 0) break;

    for (const row of data as ProfileRow[]) {
      if (wantsNotification(row.notification_preferences)) {
        results.push(row);
      }
    }

    if (data.length < BATCH_SIZE) break;
    from += BATCH_SIZE;
  }

  return results;
}

async function loadTokensForUsers(
  userIds: string[],
): Promise<Map<string, string[]>> {
  if (userIds.length === 0) return new Map();

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("device_tokens")
    .select("user_id, token")
    .in("user_id", userIds);

  if (error) throw new Error(`Failed to load device tokens: ${error.message}`);

  const grouped = new Map<string, string[]>();
  for (const row of (data || []) as DeviceTokenRow[]) {
    const list = grouped.get(row.user_id) ?? [];
    list.push(row.token);
    grouped.set(row.user_id, list);
  }
  return grouped;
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
    const dryRun = Boolean(body.dry_run);

    const copy = morningGreetingCopy();

    const profiles = await loadEligibleProfiles();
    const tokensByUser = await loadTokensForUsers(profiles.map((p) => p.id));

    // Only keep users who have at least one registered device token.
    const recipients = profiles
      .map((p) => ({
        id: p.id,
        tokens: [...new Set(tokensByUser.get(p.id) ?? [])],
      }))
      .filter((r) => r.tokens.length > 0);

    const totalTokens = recipients.reduce((n, r) => n + r.tokens.length, 0);

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        eligible_users: recipients.length,
        total_tokens: totalTokens,
        copy,
      });
    }

    let successCount = 0;
    let failureCount = 0;
    const staleTokens = new Set<string>();

    for (const recipient of recipients) {
      const results = await sendPushBatch(recipient.tokens, {
        title: copy.title,
        body: copy.body,
        data: { type: "morning_greeting", route: "/home" },
      });

      for (const result of results) {
        if (result.ok) {
          successCount += 1;
        } else {
          failureCount += 1;
          if (isStaleTokenResult(result)) staleTokens.add(result.token);
        }
      }
    }

    // Prune tokens that FCM says are no longer valid.
    if (staleTokens.size > 0) {
      const supabase = getServiceClient();
      const { error } = await supabase
        .from("device_tokens")
        .delete()
        .in("token", [...staleTokens]);

      if (error) console.warn("Failed to prune stale tokens:", error.message);
    }

    return jsonResponse(request, {
      ok: true,
      eligible_users: recipients.length,
      total_tokens: totalTokens,
      notifications_sent: successCount,
      notifications_failed: failureCount,
      stale_tokens_pruned: staleTokens.size,
      copy,
    });
  } catch (error) {
    console.error("send-morning-greeting failed:", error);
    return jsonResponse(
      request,
      { error: error instanceof Error ? error.message : "Unexpected error" },
      { status: 500 },
    );
  }
});
