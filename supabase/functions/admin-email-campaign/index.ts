import { sendEmailBatch } from "../_shared/email.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient, requireAdminUser } from "../_shared/supabase.ts";

type SegmentFilter = {
  include_app_users?: boolean;
  plan_status?: string[];
  country_code?: string[];
  min_last_seen_at?: string;
  import_batch?: string;
};

type ContactRow = {
  id: string;
  email: string;
  unsubscribed_at: string | null;
};

async function loadAppUserContactIds(filter: SegmentFilter, limit: number): Promise<string[]> {
  const supabase = getServiceClient();
  let query = supabase
    .from("profiles")
    .select("id")
    .eq("is_banned", false)
    .limit(limit);

  if (filter.plan_status && filter.plan_status.length > 0) {
    query = query.in("plan_status", filter.plan_status);
  }
  if (filter.country_code && filter.country_code.length > 0) {
    query = query.in("country_code", filter.country_code);
  }
  if (filter.min_last_seen_at) {
    query = query.gte("last_seen_at", filter.min_last_seen_at);
  }

  const { data, error } = await query;
  if (error) {
    throw new Error(`Could not load target profiles: ${error.message}`);
  }

  const rows = (data || []) as { id: string }[];
  return rows.map((row) => row.id);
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

async function resolveTargetContacts(filter: SegmentFilter, limit: number): Promise<ContactRow[]> {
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
  return eligible.slice(0, limit);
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

    const segmentFilter: SegmentFilter = body.segment_filter && typeof body.segment_filter === "object"
      ? body.segment_filter
      : {};
    const dryRun = Boolean(body.dry_run);
    const parsedLimit = Number(body.limit ?? 1000);
    const limit = Number.isFinite(parsedLimit) ? Math.min(5000, Math.max(1, Math.trunc(parsedLimit))) : 1000;

    const targetContacts = await resolveTargetContacts(segmentFilter, limit);

    const supabase = getServiceClient();
    const { data: insertedCampaign, error: insertError } = await supabase
      .from("email_campaigns")
      .insert({
        subject,
        html_body: htmlBody,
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
      });
    }

    const results = await sendEmailBatch(
      targetContacts.map((contact) => ({ contactId: contact.id, email: contact.email })),
      { subject, htmlTemplate: htmlBody },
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
