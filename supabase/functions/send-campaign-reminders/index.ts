/**
 * send-campaign-reminders
 *
 * The day-6 nudge for the weekly prize draw. Two audiences, one run:
 *
 *   1. Paid subscribers one day short of the streak bar — "one more day and
 *      you're in this week's draw".
 *   2. Free users already studying at that pace — the same fact, but the thing
 *        standing between them and an entry is a plan, not another day.
 *
 * Both come from campaign_conversion_targets() (092), so the app, the
 * dashboard and this function cannot disagree about who is close.
 *
 * Schedule: "0 17 * * *" → 17:00 UTC = 18:00 WAT. Deliberately an hour before
 * send-streak-reminders, so nobody receives two pushes in the same minute.
 *
 * Modelled on send-streak-reminders, NOT on admin-push-notification: that one
 * calls requireAdminUser() and needs an admin JWT, while call_edge_function()
 * (068) sends the anon key plus x-cron-secret. A cron calling it would 401 on
 * every single run.
 */

import { getCronSecret } from "../_shared/env.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient } from "../_shared/supabase.ts";

const MAX_TARGETS = 1_000;

type NotificationPreferences = {
  push_enabled?: boolean;
  streak_alerts?: boolean;
};

type CampaignWeek = {
  id: string;
  week_number: number;
  min_streak: number;
  top_prize_amount: number | string;
  draw_prize_amount: number | string;
  draw_prize_count: number;
  currency: string;
  status: string;
};

type ConversionTarget = {
  user_id: string;
  display_name: string | null;
  streak: number;
  days_to_qualify: number | null;
};

type Recipient = {
  userId: string;
  tokens: string[];
  title: string;
  body: string;
  bucket: "almost" | "upgrade";
};

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
}

function wantsNotification(prefs: NotificationPreferences | null): boolean {
  return (prefs?.push_enabled ?? true) && (prefs?.streak_alerts ?? true);
}

/** The week that is currently running, or null outside the campaign. */
async function loadCurrentWeek(): Promise<CampaignWeek | null> {
  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("campaign_weeks")
    .select("id, week_number, min_streak, top_prize_amount, draw_prize_amount, draw_prize_count, currency, status")
    .lte("starts_on", new Date().toISOString().slice(0, 10))
    .gte("ends_on", new Date().toISOString().slice(0, 10))
    .neq("status", "cancelled")
    .maybeSingle();

  if (error) throw new Error(`Failed to load campaign week: ${error.message}`);
  return (data as CampaignWeek | null) ?? null;
}

async function loadTargets(
  bucket: "almost" | "upgrade",
  minStreak: number,
): Promise<ConversionTarget[]> {
  const supabase = getServiceClient();
  const { data, error } = await supabase.rpc("campaign_conversion_targets", {
    p_min_streak: minStreak,
    p_bucket: bucket,
    p_limit: MAX_TARGETS,
  });

  if (error) throw new Error(`campaign_conversion_targets(${bucket}) failed: ${error.message}`);
  return (data ?? []) as ConversionTarget[];
}

/**
 * Users already told about this week. A cron can retry, and the one thing
 * worse than missing a nudge is sending the same one twice.
 */
async function alreadyNotified(weekId: string, userIds: string[]): Promise<Set<string>> {
  if (userIds.length === 0) return new Set();

  const supabase = getServiceClient();
  const seen = new Set<string>();

  for (let i = 0; i < userIds.length; i += 500) {
    const chunk = userIds.slice(i, i + 500);
    const { data, error } = await supabase
      .from("notifications")
      .select("user_id")
      .eq("kind", "campaign")
      .filter("data->>week_id", "eq", weekId)
      .in("user_id", chunk);

    if (error) {
      // Better to skip the send than to risk duplicating it.
      console.warn("Dedupe lookup failed; skipping this chunk:", error.message);
      chunk.forEach((id) => seen.add(id));
      continue;
    }
    for (const row of (data ?? []) as { user_id: string }[]) seen.add(row.user_id);
  }

  return seen;
}

async function loadPreferences(userIds: string[]) {
  const supabase = getServiceClient();
  const prefs = new Map<string, NotificationPreferences | null>();

  for (let i = 0; i < userIds.length; i += 500) {
    const { data, error } = await supabase
      .from("profiles")
      .select("id, notification_preferences")
      .in("id", userIds.slice(i, i + 500));

    if (error) throw new Error(`Failed to load preferences: ${error.message}`);
    for (const row of (data ?? []) as { id: string; notification_preferences: NotificationPreferences | null }[]) {
      prefs.set(row.id, row.notification_preferences);
    }
  }

  return prefs;
}

async function loadTokensForUsers(userIds: string[]): Promise<Map<string, string[]>> {
  if (userIds.length === 0) return new Map();

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("device_tokens")
    .select("user_id, token")
    .in("user_id", userIds);

  if (error) throw new Error(`Failed to load device tokens: ${error.message}`);

  const grouped = new Map<string, string[]>();
  for (const row of (data ?? []) as { user_id: string; token: string }[]) {
    const list = grouped.get(row.user_id) ?? [];
    list.push(row.token);
    grouped.set(row.user_id, list);
  }
  return grouped;
}

function money(currency: string, amount: number): string {
  const symbol = currency === "NGN" ? "₦" : "$";
  return symbol + Math.round(amount).toLocaleString("en-US");
}

/** The feed row is written for everyone targeted, push or not: the preference
 *  governs interruptions, not whether a message exists to read. */
async function writeFeedRows(
  weekId: string,
  rows: { userId: string; title: string; body: string }[],
): Promise<number> {
  if (rows.length === 0) return 0;

  const supabase = getServiceClient();
  const payload = rows.map((r) => ({
    user_id: r.userId,
    kind: "campaign",
    title: r.title,
    body: r.body,
    route: "/campaign",
    data: { week_id: weekId },
  }));

  let written = 0;
  for (let i = 0; i < payload.length; i += 500) {
    const chunk = payload.slice(i, i + 500);
    const { error } = await supabase.from("notifications").insert(chunk);
    if (error) {
      console.warn("Failed to write campaign feed rows:", error.message);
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

  if (!isCronAuthorised(request)) {
    return jsonResponse(request, { error: "Invalid cron secret" }, { status: 401 });
  }

  try {
    const body = await request.json().catch(() => ({}));
    const dryRun = Boolean(body.dry_run);

    const week = await loadCurrentWeek();
    if (!week) {
      // Outside the campaign, or every week cancelled. Not an error.
      return jsonResponse(request, { ok: true, skipped: "no active campaign week" });
    }

    const minStreak = week.min_streak ?? 7;
    const pool = money(
      week.currency ?? "NGN",
      Number(week.top_prize_amount ?? 0) +
        Number(week.draw_prize_amount ?? 0) * Number(week.draw_prize_count ?? 0),
    );

    // Paid, one day short. The push that actually closes the loop.
    const almost = (await loadTargets("almost", minStreak))
      .filter((t) => t.days_to_qualify === 1);

    // Free, already studying at the pace. The conversion audience: another day
    // of study is not what they are missing.
    const upgrade = (await loadTargets("upgrade", minStreak))
      .filter((t) => t.streak >= minStreak - 1);

    const candidates: Recipient[] = [
      ...almost.map((t) => ({
        userId: t.user_id,
        tokens: [] as string[],
        bucket: "almost" as const,
        title: "One more day",
        body: `Study today and you're in this week's ${pool} draw.`,
      })),
      ...upgrade.map((t) => ({
        userId: t.user_id,
        tokens: [] as string[],
        bucket: "upgrade" as const,
        title: `Your ${t.streak}-day streak is doing the hard part`,
        body: `The ${pool} draw is for subscribers. Plans start at ₦1,200/week.`,
      })),
    ];

    // A user in both buckets is a contradiction, but the paid message is the
    // truthful one if it ever happened.
    const byUser = new Map<string, Recipient>();
    for (const c of candidates) {
      if (c.bucket === "almost" || !byUser.has(c.userId)) byUser.set(c.userId, c);
    }

    const seen = await alreadyNotified(week.id, [...byUser.keys()]);
    for (const id of seen) byUser.delete(id);

    const targets = [...byUser.values()];
    const prefs = await loadPreferences(targets.map((t) => t.userId));
    const tokensByUser = await loadTokensForUsers(targets.map((t) => t.userId));

    for (const t of targets) {
      t.tokens = wantsNotification(prefs.get(t.userId) ?? null)
        ? [...new Set(tokensByUser.get(t.userId) ?? [])]
        : [];
    }

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        week_number: week.week_number,
        almost: almost.length,
        upgrade: upgrade.length,
        already_notified: seen.size,
        targeted: targets.length,
        sample: targets.slice(0, 5).map((t) => ({
          user_id: t.userId,
          bucket: t.bucket,
          title: t.title,
          body: t.body,
        })),
      });
    }

    // Written first: the feed row is the durable half, and it also serves as
    // the dedupe record if the push half fails partway through.
    const feedRows = await writeFeedRows(
      week.id,
      targets.map((t) => ({ userId: t.userId, title: t.title, body: t.body })),
    );

    let successCount = 0;
    let failureCount = 0;
    const staleTokens = new Set<string>();

    for (const t of targets) {
      if (t.tokens.length === 0) continue;

      const results = await sendPushBatch(t.tokens, {
        title: t.title,
        body: t.body,
        data: {
          type: "campaign_reminder",
          route: "/campaign",
          week_id: week.id,
          bucket: t.bucket,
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
      week_number: week.week_number,
      targeted: targets.length,
      feed_rows_written: feedRows,
      notifications_sent: successCount,
      notifications_failed: failureCount,
      stale_tokens_pruned: staleTokens.size,
    });
  } catch (error) {
    console.error("send-campaign-reminders failed:", error);
    return jsonResponse(
      request,
      { error: error instanceof Error ? error.message : "Unexpected error" },
      { status: 500 },
    );
  }
});
