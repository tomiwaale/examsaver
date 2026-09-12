import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient, requireAdminUser } from "../_shared/supabase.ts";

type NotificationPreferences = {
  push_enabled?: boolean;
};

type ProfileRow = {
  id: string;
  display_name: string;
  role: string;
  is_banned: boolean;
  notification_preferences: NotificationPreferences | null;
};

type DeviceTokenRow = {
  user_id: string;
  token: string;
  platform: "android" | "ios" | "web";
};

function toStringMap(input: unknown): Record<string, string> {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    return {};
  }

  return Object.fromEntries(
    Object.entries(input as Record<string, unknown>).map(([key, value]) => [
      key,
      String(value),
    ]),
  );
}

function pushEnabled(prefs: NotificationPreferences | null): boolean {
  return prefs?.push_enabled ?? true;
}

async function loadProfiles(
  targetUserIds: string[] | null,
  limit: number,
): Promise<ProfileRow[]> {
  const supabase = getServiceClient();
  let query = supabase
    .from("profiles")
    .select("id, display_name, role, is_banned, notification_preferences")
    .eq("is_banned", false)
    .limit(limit);

  if (targetUserIds && targetUserIds.length > 0) {
    query = query.in("id", targetUserIds);
  }

  const { data, error } = await query;
  if (error) {
    throw new Error(`Could not load target profiles: ${error.message}`);
  }

  return (data || []) as ProfileRow[];
}

async function loadTokens(
  userIds: string[],
  platforms: string[],
): Promise<Map<string, string[]>> {
  if (userIds.length === 0) {
    return new Map();
  }

  const supabase = getServiceClient();
  let query = supabase
    .from("device_tokens")
    .select("user_id, token, platform")
    .in("user_id", userIds);

  if (platforms.length > 0) {
    query = query.in("platform", platforms);
  }

  const { data, error } = await query;
  if (error) {
    throw new Error(`Could not load target device tokens: ${error.message}`);
  }

  const grouped = new Map<string, string[]>();
  for (const row of (data || []) as DeviceTokenRow[]) {
    const current = grouped.get(row.user_id) || [];
    current.push(row.token);
    grouped.set(row.user_id, current);
  }

  return grouped;
}

/// Writes the message into the in-app notification feed.
///
/// Push is fire-and-forget: a user with notifications disabled at the OS level,
/// or who swipes the shade away, would otherwise never see an admin message
/// again. The feed row is what the app's bell renders, so it is written for
/// every targeted user — including those filtered out of the push by
/// `respect_preferences`, since that preference governs interruptions, not
/// whether a message exists to read.
///
/// Never throws: a feed write failing must not fail a push that already went
/// out. Returns how many rows landed.
async function writeFeedRows(
  userIds: string[],
  row: {
    title: string;
    body: string;
    route: string;
    imageUrl?: string;
    data?: unknown;
  },
): Promise<number> {
  if (userIds.length === 0) return 0;

  const supabase = getServiceClient();
  const payload = userIds.map((userId) => ({
    user_id: userId,
    kind: "admin",
    title: row.title,
    body: row.body,
    // "home" is the push handler's default route, not a real destination worth
    // navigating to from a list that already sits on top of home.
    route: row.route && row.route !== "home" ? row.route : null,
    image_url: row.imageUrl ?? null,
    data: row.data ?? null,
  }));

  let written = 0;
  // Chunked: a broadcast can target thousands of users, and one oversized
  // insert failing would drop the whole feed for everyone.
  for (let i = 0; i < payload.length; i += 500) {
    const chunk = payload.slice(i, i + 500);
    const { error } = await supabase.from("notifications").insert(chunk);
    if (error) {
      console.warn("Failed to write notification feed rows", error.message);
      continue;
    }
    written += chunk.length;
  }

  return written;
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return emptyResponse(request, { status: 204 });
  }

  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Method not allowed" }, { status: 405 });
  }

  try {
    const adminUser = await requireAdminUser(request);
    const body = await request.json().catch(() => ({}));

    const title = typeof body.title === "string" ? body.title.trim() : "";
    const messageBody = typeof body.body === "string" ? body.body.trim() : "";
    if (!title || !messageBody) {
      return jsonResponse(
        request,
        { error: "`title` and `body` are required" },
        { status: 400 },
      );
    }

    const targetUserIds = Array.isArray(body.user_ids)
      ? [...new Set(body.user_ids.filter((value: unknown): value is string => typeof value === "string" && value.trim()))]
      : null;
    const platforms = Array.isArray(body.platforms)
      ? [...new Set(body.platforms.filter((value: unknown): value is string => typeof value === "string" && value.trim()))]
      : [];
    const dryRun = Boolean(body.dry_run);
    const respectPreferences = body.respect_preferences !== false;
    const route = typeof body.route === "string" && body.route.trim()
      ? body.route.trim()
      : "home";
    const imageUrl = typeof body.image_url === "string" && body.image_url.trim()
      ? body.image_url.trim()
      : undefined;

    const limit = targetUserIds
      ? Math.min(5000, Math.max(1, targetUserIds.length))
      : Math.min(5000, Math.max(1, Number(body.limit || 1000)));

    const profiles = await loadProfiles(targetUserIds, limit);
    const eligibleProfiles = respectPreferences
      ? profiles.filter((profile) => pushEnabled(profile.notification_preferences))
      : profiles;

    const tokensByUser = await loadTokens(
      eligibleProfiles.map((profile) => profile.id),
      platforms,
    );

    const dedupedTokens = [
      ...new Set(
        eligibleProfiles.flatMap((profile) => tokensByUser.get(profile.id) || []),
      ),
    ];

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        requested_by: adminUser.id,
        target_users: eligibleProfiles.length,
        feed_rows_would_write: profiles.length,
        target_tokens: dedupedTokens.length,
        respects_preferences: respectPreferences,
        platforms,
      });
    }

    const results = await sendPushBatch(dedupedTokens, {
      title,
      body: messageBody,
      imageUrl,
      data: {
        type: "admin_broadcast",
        route,
        sender_id: adminUser.id,
        ...toStringMap(body.data),
      },
    });

    const staleTokens = results
      .filter(isStaleTokenResult)
      .map((result) => result.token);

    if (staleTokens.length > 0) {
      const supabase = getServiceClient();
      const { error } = await supabase
        .from("device_tokens")
        .delete()
        .in("token", [...new Set(staleTokens)]);

      if (error) {
        console.warn("Failed to prune stale tokens", error.message);
      }
    }

    const successCount = results.filter((result) => result.ok).length;
    const failureCount = results.length - successCount;

    const feedRowsWritten = await writeFeedRows(
      profiles.map((profile) => profile.id),
      { title, body: messageBody, route, imageUrl, data: body.data },
    );

    return jsonResponse(request, {
      ok: true,
      requested_by: adminUser.id,
      target_users: eligibleProfiles.length,
      target_tokens: dedupedTokens.length,
      notifications_sent: successCount,
      notifications_failed: failureCount,
      feed_rows_written: feedRowsWritten,
      stale_tokens_pruned: [...new Set(staleTokens)].length,
      respects_preferences: respectPreferences,
      platforms,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Unexpected error";
    const status = message === "Missing bearer token" ||
        message === "Could not verify caller"
      ? 401
      : message === "Admin access required" ||
          message === "Banned users cannot send notifications"
      ? 403
      : 500;

    console.error("admin-push-notification failed", error);
    return jsonResponse(request, { error: message }, { status });
  }
});
