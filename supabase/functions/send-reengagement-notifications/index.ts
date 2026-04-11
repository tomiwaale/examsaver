import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { daysSince, missYouCopy } from "../_shared/notification-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

type NotificationPreferences = {
  push_enabled?: boolean;
  daily_reminder?: boolean;
};

type ProfileRow = {
  id: string;
  display_name: string;
  created_at: string;
  last_seen_at: string | null;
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

function canReceiveReengagement(prefs: NotificationPreferences | null): boolean {
  return (prefs?.push_enabled ?? true) && (prefs?.daily_reminder ?? true);
}

async function loadInactiveProfiles(
  maxUsers: number,
  inactiveBeforeIso: string,
): Promise<ProfileRow[]> {
  const supabase = getServiceClient();

  const [seenResult, unseenResult] = await Promise.all([
    supabase
      .from("profiles")
      .select("id, display_name, created_at, last_seen_at, notification_preferences")
      .eq("is_banned", false)
      .not("last_seen_at", "is", null)
      .lt("last_seen_at", inactiveBeforeIso)
      .limit(maxUsers),
    supabase
      .from("profiles")
      .select("id, display_name, created_at, last_seen_at, notification_preferences")
      .eq("is_banned", false)
      .is("last_seen_at", null)
      .lt("created_at", inactiveBeforeIso)
      .limit(maxUsers),
  ]);

  if (seenResult.error) {
    throw new Error(`Could not load inactive users: ${seenResult.error.message}`);
  }

  if (unseenResult.error) {
    throw new Error(`Could not load never-seen users: ${unseenResult.error.message}`);
  }

  const deduped = new Map<string, ProfileRow>();
  for (const row of [...(seenResult.data || []), ...(unseenResult.data || [])]) {
    deduped.set(row.id, row);
  }

  return [...deduped.values()].slice(0, maxUsers);
}

async function loadTokensForUsers(userIds: string[]): Promise<Map<string, string[]>> {
  if (userIds.length === 0) {
    return new Map();
  }

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("device_tokens")
    .select("user_id, token")
    .in("user_id", userIds);

  if (error) {
    throw new Error(`Could not load device tokens: ${error.message}`);
  }

  const grouped = new Map<string, string[]>();
  for (const row of (data || []) as DeviceTokenRow[]) {
    const current = grouped.get(row.user_id) || [];
    current.push(row.token);
    grouped.set(row.user_id, current);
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
    const minDaysAway = Math.max(1, Number(body.min_days_away || 2));
    const maxUsers = Math.min(2000, Math.max(1, Number(body.max_users || 500)));
    const dryRun = Boolean(body.dry_run);
    const route = typeof body.route === "string" && body.route.trim()
      ? body.route.trim()
      : "/home";

    const inactiveBeforeIso = new Date(
      Date.now() - minDaysAway * 24 * 60 * 60 * 1000,
    ).toISOString();

    const candidates = await loadInactiveProfiles(maxUsers, inactiveBeforeIso);
    const eligibleProfiles = candidates.filter((profile) =>
      canReceiveReengagement(profile.notification_preferences)
    );
    const tokensByUser = await loadTokensForUsers(eligibleProfiles.map((profile) => profile.id));

    const recipients = eligibleProfiles
      .map((profile) => {
        const lastActiveAt = profile.last_seen_at || profile.created_at;
        const tokens = [...new Set(tokensByUser.get(profile.id) || [])];
        return {
          ...profile,
          lastActiveAt,
          daysAway: daysSince(lastActiveAt),
          tokens,
        };
      })
      .filter((profile) => profile.tokens.length > 0);

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        candidates_found: candidates.length,
        eligible_users: recipients.length,
        total_tokens: recipients.reduce((sum, row) => sum + row.tokens.length, 0),
        sample: recipients.slice(0, 10).map((row) => ({
          user_id: row.id,
          display_name: row.display_name,
          days_away: row.daysAway,
          tokens: row.tokens.length,
        })),
      });
    }

    let successCount = 0;
    let failureCount = 0;
    const staleTokens = new Set<string>();

    for (const recipient of recipients) {
      const copy = missYouCopy(recipient.daysAway);
      const results = await sendPushBatch(recipient.tokens, {
        title: copy.title,
        body: copy.body,
        data: {
          type: "reengagement",
          route,
          days_away: String(recipient.daysAway),
          user_id: recipient.id,
        },
      });

      for (const result of results) {
        if (result.ok) {
          successCount += 1;
        } else {
          failureCount += 1;
          if (isStaleTokenResult(result)) {
            staleTokens.add(result.token);
          }
        }
      }
    }

    if (staleTokens.size > 0) {
      const supabase = getServiceClient();
      const { error } = await supabase
        .from("device_tokens")
        .delete()
        .in("token", [...staleTokens]);

      if (error) {
        console.warn("Failed to prune stale tokens", error.message);
      }
    }

    return jsonResponse(request, {
      ok: true,
      candidates_found: candidates.length,
      eligible_users: recipients.length,
      total_tokens: recipients.reduce((sum, row) => sum + row.tokens.length, 0),
      notifications_sent: successCount,
      notifications_failed: failureCount,
      stale_tokens_pruned: staleTokens.size,
    });
  } catch (error) {
    console.error("send-reengagement-notifications failed", error);
    return jsonResponse(
      request,
      { error: error instanceof Error ? error.message : "Unexpected error" },
      { status: 500 },
    );
  }
});
