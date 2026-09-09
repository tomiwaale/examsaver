/**
 * send-competition-notifications
 *
 * The competition lifecycle had no messaging at all: a student who joined a
 * competition heard nothing before it started, nothing when it opened, and
 * nothing when the results were published. This is the one function that
 * covers all four announcements, over both channels the platform already has
 * (FCM push, Resend email).
 *
 * Invoked with { competition_id, kind, notification_id? }:
 *
 *   invite        — on demand from the org dashboard, to roster entries that
 *                   have not been invited yet. Sets competition_roster
 *                   .invited_at for everyone successfully mailed, so adding a
 *                   second wave of students only mails the new ones.
 *   starting_soon — enqueued by transition_due_competitions() when starts_at
 *                   comes within the hour.
 *   live          — enqueued by the competitions status trigger, so it fires
 *                   for the auto-transition AND the manual "Go live" button.
 *   results       — same trigger, on the move to 'ended'. Personalised: each
 *                   recipient gets their own score and rank.
 *
 * Idempotency lives in the database, not here: competition_notifications has a
 * partial unique index over the three automatic kinds, and
 * enqueue_competition_notification() only calls this function when its INSERT
 * actually won. 'invite' is intentionally repeatable.
 *
 * Optional: { "dry_run": true } resolves the audience and sends nothing.
 */

import { getCronSecret } from "../_shared/env.ts";
import { sendEmailBatch, type EmailRecipient } from "../_shared/email.ts";
import { isStaleTokenResult, sendPushBatch } from "../_shared/fcm.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import {
  competitionEmailCopy,
  competitionPushCopy,
  type CompetitionContext,
  type CompetitionNotificationKind,
  type ResultContext,
} from "../_shared/competition-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

const KINDS: CompetitionNotificationKind[] = ["invite", "starting_soon", "live", "results"];

/** Resend costs money per send; a runaway roster import shouldn't drain it. */
const MAX_RECIPIENTS = 5000;

type NotificationPreferences = {
  push_enabled?: boolean;
  competition_alerts?: boolean;
};

type Recipient = {
  userId: string | null;
  rosterId: string | null;
  email: string | null;
  displayName: string | null;
  result?: ResultContext;
};

type ResultRow = {
  user_id: string | null;
  roster_id: string | null;
  display_name: string | null;
  email: string | null;
  correct_count: number;
  total_questions: number;
  percent: number | null;
  status: string;
  rank: number | null;
};

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
}

function wantsPush(prefs: NotificationPreferences | null): boolean {
  return (prefs?.push_enabled ?? true) && (prefs?.competition_alerts ?? true);
}

// ── Loading ──────────────────────────────────────────────────────────────────

async function loadCompetition(competitionId: string) {
  const supabase = getServiceClient();

  const { data, error } = await supabase
    .from("competitions")
    .select(
      "id, org_id, title, invite_code, starts_at, duration_seconds, status, organizations(name)",
    )
    .eq("id", competitionId)
    .single();

  if (error || !data) {
    throw new Error(`Competition not found: ${error?.message ?? competitionId}`);
  }

  const { count } = await supabase
    .from("competition_questions")
    .select("id", { count: "exact", head: true })
    .eq("competition_id", competitionId);

  const org = data.organizations as { name?: string } | { name?: string }[] | null;
  const orgName = Array.isArray(org) ? org[0]?.name : org?.name;

  const context: CompetitionContext = {
    title: data.title as string,
    orgName: orgName || "Your organisation",
    inviteCode: (data.invite_code as string | null) ?? null,
    startsAt: (data.starts_at as string | null) ?? null,
    durationSeconds: Number(data.duration_seconds ?? 1800),
    questionCount: count ?? 0,
  };

  return { row: data, context };
}

/**
 * Who hears about this. Built from get_competition_results, which already
 * merges the roster with everyone who actually joined — so a walk-in with no
 * roster entry and a rostered student who never showed both appear exactly
 * once, and neither is mailed twice.
 */
async function loadAudience(
  competitionId: string,
  kind: CompetitionNotificationKind,
): Promise<Recipient[]> {
  const supabase = getServiceClient();

  if (kind === "invite") {
    const { data, error } = await supabase
      .from("competition_roster")
      .select("id, email, full_name, user_id")
      .eq("competition_id", competitionId)
      .is("invited_at", null)
      .limit(MAX_RECIPIENTS);

    if (error) throw new Error(`Could not load roster: ${error.message}`);

    return (data || []).map((row) => ({
      userId: (row.user_id as string | null) ?? null,
      rosterId: row.id as string,
      email: (row.email as string | null) ?? null,
      displayName: (row.full_name as string | null) ?? null,
    }));
  }

  const { data, error } = await supabase.rpc("get_competition_results", {
    _comp_id: competitionId,
  });
  if (error) throw new Error(`Could not load audience: ${error.message}`);

  const rows = (data || []) as ResultRow[];
  const fieldSize = rows.filter((r) => r.status === "submitted").length;

  return rows
    .filter((row) => {
      // Results only concern people who actually sat the quiz. The other
      // announcements go to everyone expected, joined or merely rostered —
      // the student who hasn't joined yet is the one who most needs to hear
      // that it starts in an hour.
      if (kind === "results") return row.status === "submitted" || row.status === "in_progress";
      return true;
    })
    .slice(0, MAX_RECIPIENTS)
    .map((row) => ({
      userId: row.user_id,
      rosterId: row.roster_id,
      email: row.email,
      displayName: row.display_name,
      result: kind === "results" && row.status === "submitted"
        ? {
          correct: Number(row.correct_count ?? 0),
          total: Number(row.total_questions ?? 0),
          percent: Number(row.percent ?? 0),
          rank: row.rank ?? null,
          fieldSize,
        }
        : undefined,
    }));
}

/** device tokens for users who still want competition push, keyed by user id. */
async function loadPushTargets(userIds: string[]): Promise<Map<string, string[]>> {
  const grouped = new Map<string, string[]>();
  if (userIds.length === 0) return grouped;

  const supabase = getServiceClient();

  const { data: profiles, error: profileError } = await supabase
    .from("profiles")
    .select("id, is_banned, notification_preferences")
    .in("id", userIds);
  if (profileError) throw new Error(`Could not load profiles: ${profileError.message}`);

  const allowed = new Set(
    (profiles || [])
      .filter((p) =>
        !p.is_banned && wantsPush(p.notification_preferences as NotificationPreferences | null)
      )
      .map((p) => p.id as string),
  );
  if (allowed.size === 0) return grouped;

  const { data: tokens, error: tokenError } = await supabase
    .from("device_tokens")
    .select("user_id, token")
    .in("user_id", [...allowed]);
  if (tokenError) throw new Error(`Could not load device tokens: ${tokenError.message}`);

  for (const row of (tokens || []) as { user_id: string; token: string }[]) {
    const list = grouped.get(row.user_id) ?? [];
    list.push(row.token);
    grouped.set(row.user_id, list);
  }
  return grouped;
}

/**
 * marketing_contacts row per email address, creating one for a rostered
 * address we've never mailed before.
 *
 * The contact row is what carries the unsubscribe identity — without one there
 * is no signed unsubscribe token, and a bulk email with a dead unsubscribe link
 * is exactly the thing that gets a sending domain blocked. Imported roster
 * addresses are recorded the way 052 models any import (source 'import' plus a
 * traceable batch), and an already-unsubscribed contact is skipped here as
 * everywhere else.
 */
async function resolveContacts(
  emails: string[],
  competitionId: string,
): Promise<Map<string, string>> {
  const byEmail = new Map<string, string>();
  const unique = [...new Set(emails.filter(Boolean).map((e) => e.toLowerCase()))];
  if (unique.length === 0) return byEmail;

  const supabase = getServiceClient();

  const { data: existing, error } = await supabase
    .from("marketing_contacts")
    .select("id, email, unsubscribed_at")
    .in("email", unique);
  if (error) throw new Error(`Could not load contacts: ${error.message}`);

  const seen = new Set<string>();
  for (const row of (existing || []) as { id: string; email: string; unsubscribed_at: string | null }[]) {
    const key = row.email.toLowerCase();
    seen.add(key);
    if (!row.unsubscribed_at) byEmail.set(key, row.id);
  }

  const missing = unique.filter((email) => !seen.has(email));
  if (missing.length > 0) {
    const { data: created, error: insertError } = await supabase
      .from("marketing_contacts")
      .insert(
        missing.map((email) => ({
          email,
          source: "import",
          import_batch: `competition_roster:${competitionId}`,
        })),
      )
      .select("id, email");

    if (insertError) {
      // A contact we couldn't create just misses this email; the push still
      // goes out and the run is not a failure.
      console.warn("Could not create roster contacts:", insertError.message);
    } else {
      for (const row of (created || []) as { id: string; email: string }[]) {
        byEmail.set(row.email.toLowerCase(), row.id);
      }
    }
  }

  return byEmail;
}

// ── Sending ──────────────────────────────────────────────────────────────────

async function sendPush(
  recipients: Recipient[],
  kind: CompetitionNotificationKind,
  competitionId: string,
  context: CompetitionContext,
): Promise<{ sent: number; failed: number; pruned: number }> {
  const withUsers = recipients.filter((r) => r.userId);
  const tokensByUser = await loadPushTargets(withUsers.map((r) => r.userId as string));

  let sent = 0;
  let failed = 0;
  const stale = new Set<string>();

  for (const recipient of withUsers) {
    const tokens = tokensByUser.get(recipient.userId as string) ?? [];
    if (tokens.length === 0) continue;

    const copy = competitionPushCopy(kind, context, recipient.result);
    const results = await sendPushBatch(tokens, {
      title: copy.title,
      body: copy.body,
      data: {
        type: `competition_${kind}`,
        route: `/competitions/${competitionId}`,
        competition_id: competitionId,
      },
    });

    for (const result of results) {
      if (result.ok) sent += 1;
      else {
        failed += 1;
        if (isStaleTokenResult(result)) stale.add(result.token);
      }
    }
  }

  if (stale.size > 0) {
    const supabase = getServiceClient();
    const { error } = await supabase.from("device_tokens").delete().in("token", [...stale]);
    if (error) console.warn("Failed to prune stale tokens:", error.message);
  }

  return { sent, failed, pruned: stale.size };
}

async function sendEmails(
  recipients: Recipient[],
  kind: CompetitionNotificationKind,
  competitionId: string,
  context: CompetitionContext,
): Promise<{ sent: number; failed: number; mailedRosterIds: string[] }> {
  const mailable = recipients.filter((r) => r.email);
  const contacts = await resolveContacts(
    mailable.map((r) => r.email as string),
    competitionId,
  );

  let sent = 0;
  let failed = 0;
  const mailedRosterIds: string[] = [];

  // Results carry each recipient's own score, so they cannot share a template.
  // The other three can, but sendEmailBatch already paces one recipient at a
  // time against Resend's rate limit, so a single loop covers both cases.
  for (const recipient of mailable) {
    const contactId = contacts.get((recipient.email as string).toLowerCase());
    if (!contactId) continue; // unsubscribed, or the contact row couldn't be created

    const copy = competitionEmailCopy(kind, context, recipient.displayName, recipient.result);
    const emailRecipient: EmailRecipient = { contactId, email: recipient.email as string };

    const [result] = await sendEmailBatch([emailRecipient], {
      subject: copy.subject,
      htmlTemplate: copy.html,
      fromName: context.orgName,
    });

    if (result?.ok) {
      sent += 1;
      if (recipient.rosterId) mailedRosterIds.push(recipient.rosterId);
    } else {
      failed += 1;
      console.warn(`Competition email failed for ${recipient.email}: ${result?.errorMessage}`);
    }
  }

  return { sent, failed, mailedRosterIds };
}

// ── Bookkeeping ──────────────────────────────────────────────────────────────

async function recordOutcome(
  notificationId: string | null,
  competitionId: string,
  kind: CompetitionNotificationKind,
  fields: Record<string, unknown>,
): Promise<void> {
  const supabase = getServiceClient();

  if (notificationId) {
    await supabase.from("competition_notifications").update(fields).eq("id", notificationId);
    return;
  }

  // Called directly rather than through enqueue_competition_notification (an
  // 'invite' from the dashboard, or a manual replay): log a fresh row.
  await supabase
    .from("competition_notifications")
    .insert({ competition_id: competitionId, kind, ...fields });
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

  const body = await request.json().catch(() => ({}));
  const competitionId = typeof body.competition_id === "string" ? body.competition_id : null;
  const kind = body.kind as CompetitionNotificationKind;
  const notificationId = typeof body.notification_id === "string" ? body.notification_id : null;
  const dryRun = Boolean(body.dry_run);

  if (!competitionId || !KINDS.includes(kind)) {
    return jsonResponse(
      request,
      { error: `Provide competition_id and kind (one of ${KINDS.join(", ")})` },
      { status: 400 },
    );
  }

  try {
    const { context } = await loadCompetition(competitionId);
    const audience = await loadAudience(competitionId, kind);

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        kind,
        competition: context.title,
        recipients: audience.length,
        with_account: audience.filter((r) => r.userId).length,
        with_email: audience.filter((r) => r.email).length,
        sample_push: competitionPushCopy(kind, context, audience[0]?.result),
      });
    }

    if (audience.length === 0) {
      await recordOutcome(notificationId, competitionId, kind, {
        status: "skipped",
        recipient_count: 0,
        sent_at: new Date().toISOString(),
      });
      return jsonResponse(request, { ok: true, kind, recipients: 0, skipped: "no_audience" });
    }

    const push = await sendPush(audience, kind, competitionId, context);
    const email = await sendEmails(audience, kind, competitionId, context);

    // Only now, once the invite has actually landed, is a roster entry marked
    // invited — a failed send stays in the queue for the next attempt.
    if (kind === "invite" && email.mailedRosterIds.length > 0) {
      const supabase = getServiceClient();
      const { error } = await supabase
        .from("competition_roster")
        .update({ invited_at: new Date().toISOString() })
        .in("id", email.mailedRosterIds);
      if (error) console.warn("Could not stamp roster invited_at:", error.message);
    }

    await recordOutcome(notificationId, competitionId, kind, {
      status: push.failed + email.failed > 0 && push.sent + email.sent === 0 ? "failed" : "sent",
      recipient_count: audience.length,
      push_sent: push.sent,
      push_failed: push.failed,
      email_sent: email.sent,
      email_failed: email.failed,
      sent_at: new Date().toISOString(),
    });

    return jsonResponse(request, {
      ok: true,
      kind,
      competition: context.title,
      recipients: audience.length,
      push_sent: push.sent,
      push_failed: push.failed,
      stale_tokens_pruned: push.pruned,
      email_sent: email.sent,
      email_failed: email.failed,
      roster_marked_invited: email.mailedRosterIds.length,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Unexpected error";
    console.error("send-competition-notifications failed:", error);

    await recordOutcome(notificationId, competitionId, kind, {
      status: "failed",
      error: message,
      sent_at: new Date().toISOString(),
    }).catch(() => {});

    return jsonResponse(request, { error: message }, { status: 500 });
  }
});
