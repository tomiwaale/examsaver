import { getFirebaseServiceAccount } from "./env.ts";

export type PushPayload = {
  title: string;
  body: string;
  data?: Record<string, string>;
  imageUrl?: string;
};

export type DeliveryResult = {
  token: string;
  ok: boolean;
  errorCode?: string;
  errorMessage?: string;
};

const encoder = new TextEncoder();

let cachedAccessToken:
  | {
    token: string;
    expiresAtMs: number;
  }
  | null = null;

function toBase64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }

  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const raw = pem
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s+/g, "");

  const binary = atob(raw);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

async function createSignedJwt(): Promise<string> {
  const account = getFirebaseServiceAccount();
  const now = Math.floor(Date.now() / 1000);

  const header = { alg: "RS256", typ: "JWT" };
  const payload = {
    iss: account.clientEmail,
    sub: account.clientEmail,
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  };

  const unsignedToken = `${toBase64Url(encoder.encode(JSON.stringify(header)))}.${
    toBase64Url(encoder.encode(JSON.stringify(payload)))
  }`;

  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(account.privateKey),
    {
      name: "RSASSA-PKCS1-v1_5",
      hash: "SHA-256",
    },
    false,
    ["sign"],
  );

  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    encoder.encode(unsignedToken),
  );

  return `${unsignedToken}.${toBase64Url(new Uint8Array(signature))}`;
}

async function getAccessToken(): Promise<string> {
  if (cachedAccessToken && Date.now() < cachedAccessToken.expiresAtMs) {
    return cachedAccessToken.token;
  }

  const assertion = await createSignedJwt();
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });

  const json = await response.json();
  if (!response.ok) {
    throw new Error(`Could not mint Firebase access token: ${JSON.stringify(json)}`);
  }

  const expiresInSeconds = Number(json.expires_in || 3600);
  cachedAccessToken = {
    token: json.access_token,
    expiresAtMs: Date.now() + Math.max(60, expiresInSeconds - 60) * 1000,
  };

  return cachedAccessToken.token;
}

function getFcmError(payload: unknown): { code?: string; message?: string } {
  const error = payload && typeof payload === "object" && "error" in payload
    ? (payload as Record<string, unknown>).error
    : null;

  if (!error || typeof error !== "object") {
    return {};
  }

  const root = error as Record<string, unknown>;
  const details = Array.isArray(root.details) ? root.details : [];
  const fcmError = details.find((item) =>
    item &&
    typeof item === "object" &&
    "@type" in item &&
    (item as Record<string, unknown>)["@type"] === "type.googleapis.com/google.firebase.fcm.v1.FcmError"
  ) as Record<string, unknown> | undefined;

  return {
    code: typeof fcmError?.errorCode === "string"
      ? fcmError.errorCode
      : typeof root.status === "string"
      ? root.status
      : undefined,
    message: typeof root.message === "string" ? root.message : undefined,
  };
}

export function isStaleTokenResult(result: DeliveryResult): boolean {
  return result.errorCode === "UNREGISTERED" ||
    (result.errorCode === "NOT_FOUND" &&
      (result.errorMessage || "").toLowerCase().includes("requested entity was not found"));
}

export async function sendPushToToken(
  token: string,
  payload: PushPayload,
): Promise<DeliveryResult> {
  const account = getFirebaseServiceAccount();
  const accessToken = await getAccessToken();

  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${account.projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token,
          notification: {
            title: payload.title,
            body: payload.body,
            ...(payload.imageUrl ? { image: payload.imageUrl } : {}),
          },
          data: payload.data || {},
          android: {
            priority: "HIGH",
            notification: {
              channel_id: "quizify_notifications",
            },
          },
          apns: {
            payload: {
              aps: {
                sound: "default",
              },
            },
          },
          webpush: {
            fcm_options: {
              link: payload.data?.route?.startsWith("/")
                ? `https://app.examsaverapp.com${payload.data.route}`
                : "https://app.examsaverapp.com",
            },
          },
        },
      }),
    },
  );

  if (response.ok) {
    return { token, ok: true };
  }

  const json = await response.json().catch(() => ({}));
  const error = getFcmError(json);

  return {
    token,
    ok: false,
    errorCode: error.code,
    errorMessage: error.message,
  };
}

export async function sendPushBatch(
  tokens: string[],
  payload: PushPayload,
  concurrency = 20,
): Promise<DeliveryResult[]> {
  const uniqueTokens = [...new Set(tokens.filter(Boolean))];
  const results: DeliveryResult[] = [];

  for (let i = 0; i < uniqueTokens.length; i += concurrency) {
    const chunk = uniqueTokens.slice(i, i + concurrency);
    const chunkResults = await Promise.all(
      chunk.map((token) => sendPushToToken(token, payload)),
    );
    results.push(...chunkResults);
  }

  return results;
}
