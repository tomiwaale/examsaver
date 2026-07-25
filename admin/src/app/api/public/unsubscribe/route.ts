import { NextRequest, NextResponse } from "next/server";
import { createHmac, timingSafeEqual } from "node:crypto";
import { createAdminClient } from "@/lib/supabase/server";

// GET /api/public/unsubscribe?token=...
// Open endpoint — every marketing email links here. The token is a stateless
// HMAC-SHA256 of the contact id (minted by supabase/functions/_shared/email.ts's
// buildUnsubscribeToken), so verifying it needs no DB lookup before the update.

function htmlPage(title: string, message: string): string {
  return `<!doctype html><html><head><meta charset="utf-8" /><title>${title}</title>
<style>body{font-family:system-ui,sans-serif;max-width:480px;margin:80px auto;padding:0 24px;color:#16143a;text-align:center}
h1{font-size:20px}p{color:#57547a;line-height:1.6}</style></head>
<body><h1>${title}</h1><p>${message}</p></body></html>`;
}

function htmlResponse(title: string, message: string, status = 200): NextResponse {
  return new NextResponse(htmlPage(title, message), {
    status,
    headers: { "Content-Type": "text/html; charset=utf-8" },
  });
}

function verifyToken(token: string): string | null {
  const [encodedContactId, signatureHex] = token.split(".");
  if (!encodedContactId || !signatureHex) return null;

  const secret = process.env.UNSUBSCRIBE_TOKEN_SECRET;
  if (!secret) return null;

  let contactId: string;
  try {
    contactId = Buffer.from(encodedContactId, "base64url").toString("utf8");
  } catch {
    return null;
  }
  if (!contactId) return null;

  const expected = createHmac("sha256", secret).update(contactId).digest("hex");
  const expectedBuf = Buffer.from(expected, "hex");
  const actualBuf = Buffer.from(signatureHex, "hex");

  if (
    expectedBuf.length !== actualBuf.length ||
    !timingSafeEqual(expectedBuf, actualBuf)
  ) {
    return null;
  }

  return contactId;
}

export async function GET(req: NextRequest) {
  const token = req.nextUrl.searchParams.get("token") ?? "";
  const contactId = verifyToken(token);

  if (!contactId) {
    return htmlResponse(
      "Link no longer valid",
      "This unsubscribe link is invalid or has expired. If you'd still like to stop receiving these emails, please contact support."
    );
  }

  const supabase = createAdminClient();
  const { error } = await supabase
    .from("marketing_contacts")
    .update({ unsubscribed_at: new Date().toISOString() })
    .eq("id", contactId);

  if (error) {
    console.error("Failed to record unsubscribe", contactId, error.message);
  }

  return htmlResponse(
    "You're unsubscribed",
    "You won't receive any more marketing emails from ExamSaver at this address."
  );
}
