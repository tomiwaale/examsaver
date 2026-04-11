/**
 * send-streak-reminders
 *
 * Runs every evening. Finds users who:
 *   1. Have an active streak (streak > 0)
 *   2. Have NOT studied today (streak_last_date < today)
 *   3. Have push_enabled and daily_reminder turned on
 *
 * Sends a personalised reminder with their streak count and tells them
 * exactly what to do: MCQ, flashcard review, or fill-in-blank.
 *
 * Schedule: "0 18 * * *"  →  18:00 UTC = 19:00 WAT (7 PM Nigeria time)
 * This gives users a few hours before midnight to act.
 */

import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { streakReminderCopy } from "../_shared/notification-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

const BATCH_SIZE = 500;
const MAX_USERS = 10_000;

type NotificationPreferences = {
  push_enabled?: boolean;
  streak_alerts?: boolean;
};

type ProfileRow = {
  id: string;
  streak: number;
  streak_last_date: string | null;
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
  return (prefs?.push_enabled ?? true) && (prefs?.streak_alerts ?? true);
}

/** Returns today's date as "YYYY-MM-DD" in UTC. */
function todayUtc(): string {
  return new Date().toISOString().slice(0, 10);
}

async function loadAtRiskProfiles(): Promise<ProfileRow[]> {
  const supabase = getServiceClient();
  const today = todayUtc();
  const results: ProfileRow[] = [];
  let from = 0;

  while (results.length < MAX_USERS) {
    const { data, error } = await supabase
      .from("profiles")
      .select("id, streak, streak_last_date, notification_preferences")
      .eq("is_banned", false)
      .gt("streak", 0)               // has an active streak
      .or(`streak_last_date.is.null,streak_last_date.lt.${today}`) // hasn't studied today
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

    const profiles = await loadAtRiskProfiles();
    const tokensByUser = await loadTokensForUsers(profiles.map((p) => p.id));

    const recipients = profiles
      .map((p) => ({
        id: p.id,
        streak: p.streak,
        tokens: [...new Set(tokensByUser.get(p.id) ?? [])],
      }))
      .filter((r) => r.tokens.length > 0);

    const totalTokens = recipients.reduce((n, r) => n + r.tokens.length, 0);

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        at_risk_users: recipients.length,
        total_tokens: totalTokens,
        sample: recipients.slice(0, 5).map((r) => ({
          user_id: r.id,
          streak: r.streak,
          copy: streakReminderCopy(r.streak),
        })),
      });
    }

    let successCount = 0;
    let failureCount = 0;
    const staleTokens = new Set<string>();

    for (const recipient of recipients) {
      const copy = streakReminderCopy(recipient.streak);

      const results = await sendPushBatch(recipient.tokens, {
        title: copy.title,
        body: copy.body,
        data: {
          type: "streak_reminder",
          route: "/practice",          // deep-link straight to practice tab
          streak_days: String(recipient.streak),
        },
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
      at_risk_users: recipients.length,
      total_tokens: totalTokens,
      notifications_sent: successCount,
      notifications_failed: failureCount,
      stale_tokens_pruned: staleTokens.size,
    });
  } catch (error) {
    console.error("send-streak-reminders failed:", error);
    return jsonResponse(
      request,
      { error: error instanceof Error ? error.message : "Unexpected error" },
      { status: 500 },
    );
  }
});
