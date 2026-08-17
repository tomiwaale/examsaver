import { getResendConfig, getUnsubscribeBaseUrl, getUnsubscribeSecret } from "./env.ts";

export type EmailRecipient = {
  contactId: string;
  email: string;
};

export type EmailContent = {
  subject: string;
  htmlTemplate: string; // must contain the literal placeholder "{{unsubscribe_url}}"
  /**
   * Display name shown in the inbox, overriding whatever RESEND_FROM_EMAIL
   * carries. The address itself is never overridable — it must stay on the
   * Resend-verified domain or the send is rejected.
   */
  fromName?: string;
};

export type EmailResult = {
  contactId: string;
  email: string;
  ok: boolean;
  errorMessage?: string;
};

/**
 * Resend's published API rate limit is 10 requests/second. We pace chunks at 8
 * rather than 10 because the limit is enforced over a sliding window: a chunk
 * of exactly 10 fired within a few milliseconds can overlap the tail of the
 * previous chunk and trip the limit even when the per-second average is legal.
 * The headroom costs a couple of seconds on a large send and removes a whole
 * class of partial failure.
 */
const RESEND_REQUESTS_PER_SECOND = 8;

/** Attempts per recipient after an initial 429, before giving up on them. */
const RESEND_MAX_RETRIES = 3;

const encoder = new TextEncoder();

function toBase64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function toHex(bytes: Uint8Array): string {
  return Array.from(bytes).map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function hmacKey(secret: string): Promise<CryptoKey> {
  return crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
}

/** Stateless, verifiable-without-a-DB-lookup unsubscribe token for a contact id. */
export async function buildUnsubscribeToken(contactId: string): Promise<string> {
  const key = await hmacKey(getUnsubscribeSecret());
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(contactId));
  return `${toBase64Url(encoder.encode(contactId))}.${toHex(new Uint8Array(signature))}`;
}

async function unsubscribeUrlFor(contactId: string): Promise<string> {
  const token = await buildUnsubscribeToken(contactId);
  return `${getUnsubscribeBaseUrl()}?token=${encodeURIComponent(token)}`;
}

/**
 * Best-effort HTML → plain text for the multipart `text` alternative. A text
 * part meaningfully improves spam scoring (HTML-only mail is penalised) and is
 * what non-HTML clients fall back to. Not a full parser — good enough for the
 * simple, table-based templates we send.
 */
function htmlToText(html: string): string {
  return html
    .replace(/<\s*(br)\s*\/?\s*>/gi, "\n")
    .replace(/<\s*li[^>]*>/gi, "\n• ")
    .replace(/<\s*\/\s*(p|div|tr|h[1-6]|li|ul|table)\s*>/gi, "\n")
    // Anchors become "label (href)" so links survive in text.
    .replace(/<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>/gi, (_m, href, label) => {
      const text = String(label).replace(/<[^>]+>/g, "").trim();
      return text && text !== href ? `${text} (${href})` : href;
    })
    .replace(/<[^>]+>/g, "")
    .replace(/&nbsp;/g, " ")
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/[ \t]+/g, " ")
    .split("\n")
    .map((line) => line.trim())
    .join("\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

/**
 * Builds the From header, swapping in a custom display name when one is given.
 *
 * [configured] is RESEND_FROM_EMAIL, which may be a bare address
 * ("tomi@examsaverapp.com") or already carry a name
 * ("ExamSaver <tomi@examsaverapp.com>"). Either way only the address survives
 * — the domain is the part Resend verifies, so it is never taken from input.
 *
 * The display name is stripped of CR/LF and double quotes before use. A
 * newline in a header value would let an admin-supplied name inject arbitrary
 * SMTP headers (Bcc, Reply-To); quotes would break the RFC 5322 quoting below.
 */
export function composeFrom(configured: string, fromName?: string): string {
  const angled = configured.match(/<([^>]+)>/);
  const address = (angled ? angled[1] : configured).trim();

  const name = (fromName ?? "").replace(/[\r\n"]/g, "").trim();
  if (!name) return configured;

  return `"${name}" <${address}>`;
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

async function sendOne(
  recipient: EmailRecipient,
  content: EmailContent,
  fromEmail: string,
  apiKey: string,
  attempt = 0,
): Promise<EmailResult> {
  const unsubscribeUrl = await unsubscribeUrlFor(recipient.contactId);
  const html = content.htmlTemplate.replaceAll("{{unsubscribe_url}}", unsubscribeUrl);
  const text = htmlToText(html);

  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: composeFrom(fromEmail, content.fromName),
      to: recipient.email,
      subject: content.subject,
      html,
      text,
      headers: {
        "List-Unsubscribe": `<${unsubscribeUrl}>`,
        "List-Unsubscribe-Post": "List-Unsubscribe=One-Click",
      },
    }),
  });

  if (response.ok) {
    return { contactId: recipient.contactId, email: recipient.email, ok: true };
  }

  // A 429 means this recipient simply lost a race, not that the email is
  // undeliverable — retry rather than writing off a real user. Chunk pacing
  // keeps us near the limit; this covers the boundary cases it can't.
  if (response.status === 429 && attempt < RESEND_MAX_RETRIES) {
    const retryAfter = Number(response.headers.get("retry-after"));
    // Honour Resend's own backoff when it sends one. Otherwise grow the wait
    // per attempt, plus jitter so a whole chunk that got throttled together
    // doesn't retry in lockstep and throttle itself again.
    const waitMs = Number.isFinite(retryAfter) && retryAfter > 0
      ? retryAfter * 1000
      : 1000 * (attempt + 1) + Math.floor(Math.random() * 400);
    await sleep(waitMs);
    return sendOne(recipient, content, fromEmail, apiKey, attempt + 1);
  }

  const json = await response.json().catch(() => ({}));
  const message = typeof json?.message === "string" ? json.message : `HTTP ${response.status}`;
  return { contactId: recipient.contactId, email: recipient.email, ok: false, errorMessage: message };
}

/**
 * Sends one email per recipient (personalised unsubscribe link), a batch of
 * `concurrency` in flight at a time — mirrors sendPushBatch's shape in fcm.ts.
 * Resend's per-message send endpoint is used (not /emails/batch) since every
 * recipient needs distinct HTML (their own unsubscribe link), which the batch
 * endpoint supports too but gains nothing here over parallel single sends.
 */
export async function sendEmailBatch(
  recipients: EmailRecipient[],
  content: EmailContent,
  concurrency = RESEND_REQUESTS_PER_SECOND,
): Promise<EmailResult[]> {
  const { apiKey, fromEmail } = getResendConfig();
  const results: EmailResult[] = [];

  for (let i = 0; i < recipients.length; i += concurrency) {
    const startedAt = Date.now();

    const chunk = recipients.slice(i, i + concurrency);
    const chunkResults = await Promise.all(
      chunk.map((recipient) => sendOne(recipient, content, fromEmail, apiKey)),
    );
    results.push(...chunkResults);

    // Resend allows RESEND_REQUESTS_PER_SECOND requests per second. Awaiting a
    // chunk is NOT enough to stay under it: a chunk of 10 that resolves in
    // 200ms would immediately start the next, bursting to ~50/second and
    // failing the remainder of the send with 429s. Hold each chunk open for a
    // full second before starting the next one.
    const hasMore = i + concurrency < recipients.length;
    const elapsed = Date.now() - startedAt;
    if (hasMore && elapsed < 1000) {
      await new Promise((resolve) => setTimeout(resolve, 1000 - elapsed));
    }
  }

  return results;
}
