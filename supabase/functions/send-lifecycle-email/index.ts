/**
 * send-lifecycle-email
 *
 * Two entry points, one function:
 *
 *   1. Welcome (immediate). The on_auth_user_email_confirmed trigger (071)
 *      calls this with { "user_id": "<uuid>" } the moment a user's email
 *      becomes verified — never before, so unverified/fake addresses are
 *      never mailed. Sends the welcome email once (idempotent via
 *      email_lifecycle_sends UNIQUE(user_id, step)).
 *
 *   2. Follow-up sweep (cron). Scheduled daily with { "mode": "sweep" }.
 *      Finds users whose welcome was sent >= 3 days ago (followup_1) or
 *      >= 7 days ago (followup_2) and who haven't received that step yet.
 *      Follow-ups are anchored to the WELCOME send — never to signup date —
 *      so existing users (who never got a welcome) are never retroactively
 *      blasted when this ships.
 *
 * Optional: { "dry_run": true } counts recipients without sending.
 *
 * Unsubscribe is always respected (marketing_contacts.unsubscribed_at).
 */

import { getCronSecret } from "../_shared/env.ts";
import { sendEmailBatch, type EmailRecipient } from "../_shared/email.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import {
  type LifecycleContext,
  lifecycleEmail,
  type LifecycleStep,
} from "../_shared/lifecycle-email-copy.ts";
import { getServiceClient } from "../_shared/supabase.ts";

const DAY_MS = 24 * 60 * 60 * 1000;
const MAX_PER_STEP = 1000;

type ContactRow = {
  id: string;
  user_id: string;
  email: string;
  unsubscribed_at: string | null;
};

type LifecycleSendRow = {
  user_id: string;
  step: LifecycleStep;
  status: string;
  sent_at: string;
};

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
}

/** Contact (id/email/unsubscribed) for a set of user ids, keyed by user_id. */
async function loadContactsByUserId(userIds: string[]): Promise<Map<string, ContactRow>> {
  const map = new Map<string, ContactRow>();
  if (userIds.length === 0) return map;

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("marketing_contacts")
    .select("id, user_id, email, unsubscribed_at")
    .in("user_id", userIds);
  if (error) throw new Error(`Could not load contacts: ${error.message}`);

  for (const row of (data || []) as ContactRow[]) {
    if (row.user_id) map.set(row.user_id, row);
  }
  return map;
}

/** display_name per user id. */
async function loadNamesByUserId(userIds: string[]): Promise<Map<string, string | null>> {
  const map = new Map<string, string | null>();
  if (userIds.length === 0) return map;

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("profiles")
    .select("id, display_name")
    .in("id", userIds);
  if (error) throw new Error(`Could not load profiles: ${error.message}`);

  for (const row of (data || []) as { id: string; display_name: string | null }[]) {
    map.set(row.id, row.display_name);
  }
  return map;
}

/**
 * Activation + first onboarding subject per user, for followup_1's copy.
 * Best-effort: without it the email still goes, just unpersonalised.
 */
async function loadContextByUserId(userIds: string[]): Promise<Map<string, LifecycleContext>> {
  const map = new Map<string, LifecycleContext>();
  if (userIds.length === 0) return map;

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("profiles")
    .select("id, xp, study_subjects")
    .in("id", userIds);
  if (error) {
    console.warn(`[lifecycle] context unavailable: ${error.message}`);
    return map;
  }

  for (const row of (data || []) as { id: string; xp: number | null; study_subjects: string[] | null }[]) {
    map.set(row.id, {
      activated: (row.xp ?? 0) > 0,
      subject: row.study_subjects?.[0] ?? null,
    });
  }
  return map;
}

/** Records one send outcome; UNIQUE(user_id, step) keeps it idempotent. */
async function recordSend(
  userId: string,
  contactId: string | null,
  step: LifecycleStep,
  ok: boolean,
  errorMessage: string | null,
): Promise<void> {
  const supabase = getServiceClient();
  await supabase
    .from("email_lifecycle_sends")
    .upsert(
      {
        user_id: userId,
        contact_id: contactId,
        step,
        status: ok ? "sent" : "failed",
        error: errorMessage,
        sent_at: new Date().toISOString(),
      },
      { onConflict: "user_id,step" },
    );
}

/** Sends one lifecycle step to a set of (userId -> recipient) and records each. */
async function sendStep(
  step: LifecycleStep,
  recipients: {
    userId: string;
    recipient: EmailRecipient;
    displayName: string | null;
    context?: LifecycleContext;
  }[],
  dryRun: boolean,
): Promise<{ attempted: number; sent: number; failed: number }> {
  if (recipients.length === 0) return { attempted: 0, sent: 0, failed: 0 };
  if (dryRun) return { attempted: recipients.length, sent: 0, failed: 0 };

  let sent = 0;
  let failed = 0;

  // Each recipient's copy is personalised (name), so send one-by-one and thread
  // the per-recipient template through sendEmailBatch's single-recipient shape.
  for (const { userId, recipient, displayName, context } of recipients) {
    const copy = lifecycleEmail(step, displayName, context);
    const [result] = await sendEmailBatch([recipient], {
      subject: copy.subject,
      htmlTemplate: copy.html,
    });
    if (result?.ok) sent++;
    else failed++;
    await recordSend(userId, recipient.contactId, step, Boolean(result?.ok), result?.errorMessage ?? null);
  }

  return { attempted: recipients.length, sent, failed };
}

async function handleWelcome(userId: string, dryRun: boolean) {
  const supabase = getServiceClient();

  // Only a *successful* welcome blocks a resend — a prior 'failed' row (e.g. sent
  // before the Resend domain was verified) stays retryable and is overwritten by
  // the upsert in recordSend.
  const { data: existing } = await supabase
    .from("email_lifecycle_sends")
    .select("status")
    .eq("user_id", userId)
    .eq("step", "welcome")
    .maybeSingle();
  if (existing?.status === "sent") {
    return { step: "welcome", skipped: "already_sent" };
  }

  const [names, contacts] = await Promise.all([
    loadNamesByUserId([userId]),
    loadContactsByUserId([userId]),
  ]);
  const contact = contacts.get(userId);
  if (!contact) return { step: "welcome", skipped: "no_contact" };
  if (contact.unsubscribed_at) return { step: "welcome", skipped: "unsubscribed" };

  const stats = await sendStep(
    "welcome",
    [{
      userId,
      recipient: { contactId: contact.id, email: contact.email },
      displayName: names.get(userId) ?? null,
    }],
    dryRun,
  );

  return { step: "welcome", dry_run: dryRun, ...stats };
}

async function handleSweep(dryRun: boolean) {
  const supabase = getServiceClient();
  const now = Date.now();

  const { data: sends, error } = await supabase
    .from("email_lifecycle_sends")
    .select("user_id, step, status, sent_at");
  if (error) throw new Error(`Could not load lifecycle sends: ${error.message}`);

  const rows = (sends || []) as LifecycleSendRow[];
  const welcomeAt = new Map<string, number>();
  const hasFollowup1 = new Set<string>();
  const hasFollowup2 = new Set<string>();

  for (const row of rows) {
    if (row.step === "welcome" && row.status === "sent") {
      welcomeAt.set(row.user_id, new Date(row.sent_at).getTime());
    } else if (row.step === "followup_1") {
      hasFollowup1.add(row.user_id);
    } else if (row.step === "followup_2") {
      hasFollowup2.add(row.user_id);
    }
  }

  const due1: string[] = [];
  const due2: string[] = [];
  for (const [userId, sentAt] of welcomeAt) {
    if (now - sentAt >= 3 * DAY_MS && !hasFollowup1.has(userId)) due1.push(userId);
    if (now - sentAt >= 7 * DAY_MS && !hasFollowup2.has(userId)) due2.push(userId);
  }

  const cappedDue1 = due1.slice(0, MAX_PER_STEP);
  const cappedDue2 = due2.slice(0, MAX_PER_STEP);
  const allUsers = [...new Set([...cappedDue1, ...cappedDue2])];

  const [names, contacts, contexts] = await Promise.all([
    loadNamesByUserId(allUsers),
    loadContactsByUserId(allUsers),
    loadContextByUserId(allUsers),
  ]);

  const buildRecipients = (userIds: string[]) =>
    userIds
      .map((userId) => {
        const contact = contacts.get(userId);
        if (!contact || contact.unsubscribed_at) return null;
        return {
          userId,
          recipient: { contactId: contact.id, email: contact.email } as EmailRecipient,
          displayName: names.get(userId) ?? null,
          context: contexts.get(userId),
        };
      })
      .filter((value): value is NonNullable<typeof value> => value !== null);

  const followup1 = await sendStep("followup_1", buildRecipients(cappedDue1), dryRun);
  const followup2 = await sendStep("followup_2", buildRecipients(cappedDue2), dryRun);

  return { mode: "sweep", dry_run: dryRun, followup_1: followup1, followup_2: followup2 };
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return emptyResponse(request, { status: 204 });
  }
  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Method not allowed" }, { status: 405 });
  }
  if (!isCronAuthorised(request)) {
    return jsonResponse(request, { error: "Unauthorized" }, { status: 401 });
  }

  try {
    const body = await request.json().catch(() => ({}));
    const dryRun = Boolean(body.dry_run);

    if (typeof body.user_id === "string" && body.user_id) {
      return jsonResponse(request, await handleWelcome(body.user_id, dryRun));
    }
    if (body.mode === "sweep") {
      return jsonResponse(request, await handleSweep(dryRun));
    }

    return jsonResponse(
      request,
      { error: "Provide either `user_id` (welcome) or `mode: \"sweep\"` (follow-ups)" },
      { status: 400 },
    );
  } catch (error) {
    const message = error instanceof Error ? error.message : "Unexpected error";
    console.error("send-lifecycle-email failed", error);
    return jsonResponse(request, { error: message }, { status: 500 });
  }
});
