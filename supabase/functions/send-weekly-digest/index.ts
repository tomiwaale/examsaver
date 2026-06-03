/**
 * send-weekly-digest
 *
 * Every Sunday, sends each user a personalised recap of their week:
 * cards reviewed, current streak, and challenges won.
 * Users with no activity this week receive a re-engagement message instead.
 *
 * Schedule: 0 10 * * 0  (10:00 UTC / 11:00 WAT every Sunday)
 *
 * Optional JSON body:
 *   { "dry_run": true }  — counts recipients without sending
 */

import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { weeklyDigestCopy } from "../_shared/notification-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

const BATCH_SIZE = 500;
const MAX_USERS = 20_000;

type NotificationPreferences = {
  push_enabled?: boolean;
  weekly_digest?: boolean;
};

type ProfileRow = {
  id: string;
  streak: number;
  notification_preferences: NotificationPreferences | null;
};

type DeviceTokenRow = {
  user_id: string;
  token: string;
};

type WeeklyStats = {
  user_id: string;
  cards_reviewed: number;
  challenges_won: number;
};

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
}

function wantsDigest(prefs: NotificationPreferences | null): boolean {
  return (prefs?.push_enabled ?? true) && (prefs?.weekly_digest !== false);
}

/** Monday 00:00 UTC of the current week. */
function getWeekStart(): Date {
  const now = new Date();
  const day = now.getUTCDay(); // 0=Sun … 6=Sat
  const daysToMonday = day === 0 ? 6 : day - 1;
  const monday = new Date(now);
  monday.setUTCDate(now.getUTCDate() - daysToMonday);
  monday.setUTCHours(0, 0, 0, 0);
  return monday;
}

async function loadEligibleProfiles(): Promise<ProfileRow[]> {
  const supabase = getServiceClient();
  const results: ProfileRow[] = [];
  let from = 0;

  while (results.length < MAX_USERS) {
    const { data, error } = await supabase
      .from("profiles")
      .select("id, streak, notification_preferences")
      .eq("is_banned", false)
      .range(from, from + BATCH_SIZE - 1);

    if (error) throw new Error(`Failed to load profiles: ${error.message}`);
    if (!data || data.length === 0) break;

    for (const row of data as ProfileRow[]) {
      if (wantsDigest(row.notification_preferences)) results.push(row);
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

  if (error) throw new Error(`Failed to load tokens: ${error.message}`);

  const grouped = new Map<string, string[]>();
  for (const row of (data || []) as DeviceTokenRow[]) {
    const list = grouped.get(row.user_id) ?? [];
    list.push(row.token);
    grouped.set(row.user_id, list);
  }
  return grouped;
}

/**
 * Calls the get_weekly_stats DB function which aggregates card reviews
 * and challenge wins for the current week in a single query.
 */
async function loadWeeklyStats(
  weekStart: Date,
): Promise<Map<string, WeeklyStats>> {
  const supabase = getServiceClient();
  const { data, error } = await supabase.rpc("get_weekly_stats", {
    week_start: weekStart.toISOString(),
  });

  if (error) throw new Error(`Failed to load weekly stats: ${error.message}`);

  const statsMap = new Map<string, WeeklyStats>();
  for (const row of (data || []) as WeeklyStats[]) {
    statsMap.set(row.user_id, row);
  }
  return statsMap;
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

    const weekStart = getWeekStart();

    const [profiles, statsMap] = await Promise.all([
      loadEligibleProfiles(),
      loadWeeklyStats(weekStart),
    ]);

    const tokensByUser = await loadTokensForUsers(profiles.map((p) => p.id));

    const recipients = profiles
      .map((p) => ({
        id: p.id,
        streak: p.streak ?? 0,
        tokens: [...new Set(tokensByUser.get(p.id) ?? [])],
        stats: statsMap.get(p.id) ?? { user_id: p.id, cards_reviewed: 0, challenges_won: 0 },
      }))
      .filter((r) => r.tokens.length > 0);

    const totalTokens = recipients.reduce((n, r) => n + r.tokens.length, 0);

    if (dryRun) {
      const activeCount = recipients.filter(
        (r) => r.stats.cards_reviewed > 0 || r.stats.challenges_won > 0,
      ).length;
      return jsonResponse(request, {
        dry_run: true,
        eligible_users: recipients.length,
        active_users: activeCount,
        inactive_users: recipients.length - activeCount,
        total_tokens: totalTokens,
        week_start: weekStart.toISOString(),
      });
    }

    let successCount = 0;
    let failureCount = 0;
    const staleTokens = new Set<string>();

    for (const recipient of recipients) {
      const copy = weeklyDigestCopy(
        recipient.stats.cards_reviewed,
        recipient.streak,
        recipient.stats.challenges_won,
      );

      const results = await sendPushBatch(recipient.tokens, {
        title: copy.title,
        body: copy.body,
        data: { type: "weekly_digest", route: "/home" },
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
      week_start: weekStart.toISOString(),
      eligible_users: recipients.length,
      total_tokens: totalTokens,
      notifications_sent: successCount,
      notifications_failed: failureCount,
      stale_tokens_pruned: staleTokens.size,
    });
  } catch (error) {
    console.error("send-weekly-digest failed:", error);
    return jsonResponse(
      request,
      { error: error instanceof Error ? error.message : "Unexpected error" },
      { status: 500 },
    );
  }
});
