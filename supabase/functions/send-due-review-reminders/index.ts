/**
 * send-due-review-reminders
 *
 * Runs daily. Finds users who currently have flashcards due for
 * spaced-repetition re-review, per get_due_review_counts() — a plain
 * filter over card_reviews, which holds one current-state row per
 * card (unique on user_id, study_set_id, card_id since migration 009).
 *
 * Self-limiting: a user drops out of the recipient list the moment
 * their due count hits 0 (they reviewed, or never had a due card),
 * so this never nags someone who's already caught up.
 *
 * Schedule: "0 13 * * *"  →  13:00 UTC = 14:00 WAT (early afternoon)
 */

import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { dueReviewCopy } from "../_shared/notification-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

type NotificationPreferences = {
  push_enabled?: boolean;
  review_reminders?: boolean;
};

type ProfileRow = {
  id: string;
  is_banned: boolean;
  notification_preferences: NotificationPreferences | null;
};

type DueCountRow = {
  user_id: string;
  due_count: number;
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
  return (prefs?.push_enabled ?? true) && (prefs?.review_reminders ?? true);
}

async function loadDueCounts(): Promise<DueCountRow[]> {
  const supabase = getServiceClient();
  const { data, error } = await supabase.rpc("get_due_review_counts");
  if (error) throw new Error(`Failed to load due review counts: ${error.message}`);
  return (data || []) as DueCountRow[];
}

async function loadEligibleProfiles(
  userIds: string[],
): Promise<Map<string, ProfileRow>> {
  if (userIds.length === 0) return new Map();

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("profiles")
    .select("id, is_banned, notification_preferences")
    .in("id", userIds);

  if (error) throw new Error(`Failed to load profiles: ${error.message}`);

  const map = new Map<string, ProfileRow>();
  for (const row of (data || []) as ProfileRow[]) {
    if (!row.is_banned && wantsNotification(row.notification_preferences)) {
      map.set(row.id, row);
    }
  }
  return map;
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

    const dueCounts = await loadDueCounts();
    const eligibleProfiles = await loadEligibleProfiles(
      dueCounts.map((d) => d.user_id),
    );
    const tokensByUser = await loadTokensForUsers([...eligibleProfiles.keys()]);

    const recipients = dueCounts
      .filter((d) => eligibleProfiles.has(d.user_id))
      .map((d) => ({
        id: d.user_id,
        dueCount: Number(d.due_count),
        tokens: [...new Set(tokensByUser.get(d.user_id) ?? [])],
      }))
      .filter((r) => r.tokens.length > 0);

    const totalTokens = recipients.reduce((n, r) => n + r.tokens.length, 0);

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        due_users: recipients.length,
        total_tokens: totalTokens,
        sample: recipients.slice(0, 5).map((r) => ({
          user_id: r.id,
          due_count: r.dueCount,
          copy: dueReviewCopy(r.dueCount),
        })),
      });
    }

    let successCount = 0;
    let failureCount = 0;
    const staleTokens = new Set<string>();

    for (const recipient of recipients) {
      const copy = dueReviewCopy(recipient.dueCount);

      const results = await sendPushBatch(recipient.tokens, {
        title: copy.title,
        body: copy.body,
        data: {
          type: "review_due",
          route: "/practice",         // deep-link straight to practice tab
          due_count: String(recipient.dueCount),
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
      due_users: recipients.length,
      total_tokens: totalTokens,
      notifications_sent: successCount,
      notifications_failed: failureCount,
      stale_tokens_pruned: staleTokens.size,
    });
  } catch (error) {
    console.error("send-due-review-reminders failed:", error);
    return jsonResponse(
      request,
      { error: error instanceof Error ? error.message : "Unexpected error" },
      { status: 500 },
    );
  }
});
