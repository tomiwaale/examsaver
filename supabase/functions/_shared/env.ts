type FirebaseServiceAccount = {
  projectId: string;
  clientEmail: string;
  privateKey: string;
};

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) {
    throw new Error(`Missing required environment variable: ${name}`);
  }
  return value;
}

function normalisePrivateKey(value: string): string {
  return value.replace(/\\n/g, "\n");
}

export function getSupabaseConfig() {
  return {
    url: requiredEnv("SUPABASE_URL"),
    serviceRoleKey: requiredEnv("SUPABASE_SERVICE_ROLE_KEY"),
  };
}

export function getCronSecret(): string | null {
  return Deno.env.get("REENGAGEMENT_CRON_SECRET")?.trim() || null;
}

export function getFirebaseServiceAccount(): FirebaseServiceAccount {
  const rawJson = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON")?.trim();
  if (rawJson) {
    const parsed = JSON.parse(rawJson);
    return {
      projectId: parsed.project_id,
      clientEmail: parsed.client_email,
      privateKey: normalisePrivateKey(parsed.private_key),
    };
  }

  return {
    projectId: requiredEnv("FIREBASE_PROJECT_ID"),
    clientEmail: requiredEnv("FIREBASE_CLIENT_EMAIL"),
    privateKey: normalisePrivateKey(requiredEnv("FIREBASE_PRIVATE_KEY")),
  };
}

export function getResendConfig() {
  return {
    apiKey: requiredEnv("RESEND_API_KEY"),
    fromEmail: requiredEnv("RESEND_FROM_EMAIL"),
  };
}

export function getUnsubscribeSecret(): string {
  return requiredEnv("UNSUBSCRIBE_TOKEN_SECRET");
}

// e.g. "https://admin.examsaverapp.com/api/public/unsubscribe" — the Next.js
// admin app's public unsubscribe route, not an edge function (see admin-email-campaign).
export function getUnsubscribeBaseUrl(): string {
  return requiredEnv("UNSUBSCRIBE_BASE_URL").replace(/\/+$/, "");
}
