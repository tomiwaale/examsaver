// Base URL of the Python backend.
//
// BACKEND_URL is the server-side override (set it to point a deployment at a
// staging backend, or to http://localhost:8000 when running the backend
// locally). NEXT_PUBLIC_API_BASE_URL is the same value under the name the
// browser-side code uses — accepted here so a deployment only has to set one
// of the two. Without either we fall back to production rather than failing
// the request: the guest room page (src/app/room/[token]/page.tsx) and the
// Flutter app both hard-code the same default, and an unset env var used to
// turn every question-generation call into "Backend is not configured".
const DEFAULT_BACKEND_URL = "https://giving-courtesy-production.up.railway.app";

export function backendUrl(): string {
  const url =
    process.env.BACKEND_URL ||
    process.env.NEXT_PUBLIC_API_BASE_URL ||
    DEFAULT_BACKEND_URL;
  return url.replace(/\/+$/, "");
}

/**
 * Parses a backend response as JSON, tolerating non-JSON bodies. The backend
 * sits behind a proxy that answers with an HTML page for gateway errors and
 * upload size limits, and blindly calling res.json() on those turned a
 * legible "upload too large" into a JSON parse error for the org admin.
 */
export async function readJson(res: Response): Promise<Record<string, unknown>> {
  const text = await res.text();
  try {
    return text ? JSON.parse(text) : {};
  } catch {
    return { detail: `Backend returned ${res.status} ${res.statusText}`.trim() };
  }
}
