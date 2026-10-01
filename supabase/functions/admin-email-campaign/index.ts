import { sendEmailBatch } from "../_shared/email.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient, requireAdminUser } from "../_shared/supabase.ts";

type SegmentFilter = {
  include_app_users?: boolean;
  plan_status?: string[];
  country_code?: string[];
  min_last_seen_at?: string;
  /**
   * all: no activity restriction
   * inactive: no app open in the selected period
   * never_engaged: no session or feature visit since registering
   * reengagement: either inactive or never engaged
   */
  engagement_state?: "all" | "inactive" | "never_engaged" | "reengagement";
  inactive_days?: number;
  import_batch?: string;
  /**
   * Explicit recipient list. When present this is EXCLUSIVE — every other
   * filter is ignored and only these addresses are mailed. Anything else would
   * mean "send to this one person" could quietly also mail the whole app.
   */
  emails?: string[];
};

/** Guardrail on the generated OR filter; well above any hand-picked list. */
const MAX_EXPLICIT_EMAILS = 200;

type ContactRow = {
  id: string;
  email: string;
  unsubscribed_at: string | null;
};

async function loadAppUserContactIds(filter: SegmentFilter, limit: number): Promise<string[]> {
  const supabase = getServiceClient();
  const engagementState = ["all", "inactive", "never_engaged", "reengagement"].includes(
    filter.engagement_state ?? "all",
  )
    ? filter.engagement_state ?? "all"
    : "all";
  const rawInactiveDays = Number(filter.inactive_days ?? 14);
  const inactiveDays = Number.isFinite(rawInactiveDays)
    ? Math.min(3650, Math.max(1, Math.trunc(rawInactiveDays)))
    : 14;
  const inactiveBefore = engagementState === "all"
    ? null
    : new Date(Date.now() - inactiveDays * 24 * 60 * 60 * 1000).toISOString();

  const { data, error } = await supabase.rpc("email_campaign_target_user_ids", {
    p_plan_status: filter.plan_status && filter.plan_status.length > 0 ? filter.plan_status : null,
    p_country_code: filter.country_code && filter.country_code.length > 0 ? filter.country_code : null,
    p_min_last_seen_at: filter.min_last_seen_at ?? null,
    p_engagement_state: engagementState,
    p_inactive_before: inactiveBefore,
    p_limit: limit,
  });
  if (error) {
    throw new Error(`Could not load target profiles: ${error.message}`);
  }

  const rows = (data || []) as { user_id: string }[];
  return rows.map((row) => row.user_id);
}

async function loadContactsForUserIds(userIds: string[]): Promise<ContactRow[]> {
  if (userIds.length === 0) {
    return [];
  }

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("marketing_contacts")
    .select("id, email, unsubscribed_at")
    .in("user_id", userIds);

  if (error) {
    throw new Error(`Could not load target contacts: ${error.message}`);
  }

  return (data || []) as ContactRow[];
}

async function loadImportBatchContacts(importBatch: string): Promise<ContactRow[]> {
  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("marketing_contacts")
    .select("id, email, unsubscribed_at")
    .eq("source", "import")
    .eq("import_batch", importBatch);

  if (error) {
    throw new Error(`Could not load import batch contacts: ${error.message}`);
  }

  return (data || []) as ContactRow[];
}

/**
 * Looks up contacts by address, case-insensitively.
 *
 * marketing_contacts enforces uniqueness on lower(email) but stores whatever
 * case it was given, so an `in` filter would miss "Tomi@..." when the admin
 * types "tomi@...". Matching with ilike keeps the two consistent.
 *
 * Only existing contacts can be targeted: the per-recipient unsubscribe URL is
 * signed from contact.id, so an address with no contact row has nothing to
 * sign. Unknown addresses are reported back rather than silently dropped.
 */
async function loadContactsByEmails(
  emails: string[],
): Promise<{ contacts: ContactRow[]; unmatched: string[] }> {
  const wanted = [
    ...new Set(
      emails
        .map((email) => email.trim().toLowerCase())
        // Commas and parens would break out of the PostgREST or() grammar.
        .filter((email) => email.includes("@") && !/[(),]/.test(email)),
    ),
  ].slice(0, MAX_EXPLICIT_EMAILS);

  if (wanted.length === 0) return { contacts: [], unmatched: [] };

  const supabase = getServiceClient();
  const { data, error } = await supabase
    .from("marketing_contacts")
    .select("id, email, unsubscribed_at")
    .or(wanted.map((email) => `email.ilike.${email}`).join(","));

  if (error) throw new Error(`Could not resolve recipients: ${error.message}`);

  const contacts = (data ?? []) as ContactRow[];
  const found = new Set(contacts.map((contact) => contact.email.toLowerCase()));
  return {
    contacts,
    unmatched: wanted.filter((email) => !found.has(email)),
  };
}

async function resolveTargetContacts(
  filter: SegmentFilter,
  limit: number,
): Promise<{ contacts: ContactRow[]; unmatched: string[] }> {
  // Explicit list short-circuits everything else.
  if (filter.emails && filter.emails.length > 0) {
    const { contacts, unmatched } = await loadContactsByEmails(filter.emails);
    return {
      contacts: contacts.filter((contact) => !contact.unsubscribed_at),
      unmatched,
    };
  }

  const byId = new Map<string, ContactRow>();

  if (filter.include_app_users !== false) {
    const userIds = await loadAppUserContactIds(filter, limit);
    for (const contact of await loadContactsForUserIds(userIds)) {
      byId.set(contact.id, contact);
    }
  }

  if (filter.import_batch) {
    for (const contact of await loadImportBatchContacts(filter.import_batch)) {
      byId.set(contact.id, contact);
    }
  }

  // Unsubscribe is never bypassable — no override flag, unlike push's respect_preferences.
  const eligible = [...byId.values()].filter((contact) => !contact.unsubscribed_at);
  return { contacts: eligible.slice(0, limit), unmatched: [] };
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

    const subject = typeof body.subject === "string" ? body.subject.trim() : "";
    const htmlBody = typeof body.html_body === "string" ? body.html_body.trim() : "";
    if (!subject || !htmlBody) {
      return jsonResponse(request, { error: "`subject` and `html_body` are required" }, { status: 400 });
    }
    if (!htmlBody.includes("{{unsubscribe_url}}")) {
      return jsonResponse(
        request,
        { error: "`html_body` must contain the {{unsubscribe_url}} placeholder" },
        { status: 400 },
      );
    }

    // Optional inbox display name. Blank falls back to RESEND_FROM_EMAIL.
    // Strip CR/LF here as well as in composeFrom: this value is persisted, and
    // a stored newline would be an injection waiting for the next reader.
    const rawFromName = typeof body.from_name === "string"
      ? body.from_name.replace(/[\r\n]/g, "").trim()
      : "";
    if (rawFromName.length > 60) {
      return jsonResponse(request, { error: "`from_name` must be 60 characters or fewer" }, { status: 400 });
    }
    const fromName = rawFromName || null;

    const segmentFilter: SegmentFilter = body.segment_filter && typeof body.segment_filter === "object"
      ? body.segment_filter
      : {};
    const dryRun = Boolean(body.dry_run);
    const parsedLimit = Number(body.limit ?? 1000);
    const limit = Number.isFinite(parsedLimit) ? Math.min(5000, Math.max(1, Math.trunc(parsedLimit))) : 1000;

    const { contacts: targetContacts, unmatched } = await resolveTargetContacts(segmentFilter, limit);

    const supabase = getServiceClient();
    const { data: insertedCampaign, error: insertError } = await supabase
      .from("email_campaigns")
      .insert({
        subject,
        html_body: htmlBody,
        from_name: fromName,
        segment_filter: segmentFilter,
        status: "draft",
        created_by: adminUser.id,
        target_count: targetContacts.length,
      })
      .select("id")
      .single();

    if (insertError || !insertedCampaign) {
      throw new Error(`Could not create campaign record: ${insertError?.message}`);
    }

    const campaign = insertedCampaign as { id: string };

    if (dryRun) {
      return jsonResponse(request, {
        dry_run: true,
        campaign_id: campaign.id,
        requested_by: adminUser.id,
        target_contacts: targetContacts.length,
        // Addresses with no marketing_contacts row. Surfaced so a typo reads as
        // "1 of 2 matched" rather than a send that quietly reaches nobody.
        unmatched_emails: unmatched,
      });
    }

    const results = await sendEmailBatch(
      targetContacts.map((contact) => ({ contactId: contact.id, email: contact.email })),
      { subject, htmlTemplate: htmlBody, fromName: fromName ?? undefined },
    );

    const sentCount = results.filter((result) => result.ok).length;
    const failedCount = results.length - sentCount;

    // Distinct failure reasons from Resend (was previously discarded — only
    // console.error'd — leaving a bare "failed" status with no diagnosis).
    const errorSample = [
      ...new Set(
        results
          .filter((result) => !result.ok && result.errorMessage)
          .map((result) => result.errorMessage as string),
      ),
    ].slice(0, 5);
    const errorText = errorSample.length > 0 ? errorSample.join(" | ") : null;

    await supabase
      .from("email_campaigns")
      .update({
        status: failedCount > 0 && sentCount === 0 ? "failed" : "sent",
        sent_count: sentCount,
        failed_count: failedCount,
        error: errorText,
        sent_at: new Date().toISOString(),
      })
      .eq("id", campaign.id);

    return jsonResponse(request, {
      ok: true,
      campaign_id: campaign.id,
      requested_by: adminUser.id,
      target_contacts: targetContacts.length,
      emails_sent: sentCount,
      emails_failed: failedCount,
      errors: errorSample,
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Unexpected error";
    const status = message === "Missing bearer token" || message === "Could not verify caller"
      ? 401
      : message === "Admin access required" || message === "Banned users cannot send notifications"
      ? 403
      : 500;

    console.error("admin-email-campaign failed", error);
    return jsonResponse(request, { error: message }, { status });
  }
});
