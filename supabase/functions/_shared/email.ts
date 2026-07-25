import { getResendConfig, getUnsubscribeBaseUrl, getUnsubscribeSecret } from "./env.ts";

export type EmailRecipient = {
  contactId: string;
  email: string;
};

export type EmailContent = {
  subject: string;
  htmlTemplate: string; // must contain the literal placeholder "{{unsubscribe_url}}"
};

export type EmailResult = {
  contactId: string;
  email: string;
  ok: boolean;
  errorMessage?: string;
};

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

async function sendOne(
  recipient: EmailRecipient,
  content: EmailContent,
  fromEmail: string,
  apiKey: string,
): Promise<EmailResult> {
  const unsubscribeUrl = await unsubscribeUrlFor(recipient.contactId);
  const html = content.htmlTemplate.replaceAll("{{unsubscribe_url}}", unsubscribeUrl);

  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: fromEmail,
      to: recipient.email,
      subject: content.subject,
      html,
      headers: {
        "List-Unsubscribe": `<${unsubscribeUrl}>`,
        "List-Unsubscribe-Post": "List-Unsubscribe=One-Click",
      },
    }),
  });

  if (response.ok) {
    return { contactId: recipient.contactId, email: recipient.email, ok: true };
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
  concurrency = 10,
): Promise<EmailResult[]> {
  const { apiKey, fromEmail } = getResendConfig();
  const results: EmailResult[] = [];

  for (let i = 0; i < recipients.length; i += concurrency) {
    const chunk = recipients.slice(i, i + concurrency);
    const chunkResults = await Promise.all(
      chunk.map((recipient) => sendOne(recipient, content, fromEmail, apiKey)),
    );
    results.push(...chunkResults);
  }

  return results;
}
