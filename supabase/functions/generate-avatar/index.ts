/**
 * generate-avatar
 *
 * Gives a brand-new account an illustrated DiceBear face instead of a grey
 * circle with one letter in it. Called by the on_profile_created trigger
 * (migration 093) with { "user_id": "<uuid>" } the moment handle_new_user
 * writes the profile row.
 *
 * The PNG is fetched from api.dicebear.com ONCE, stored in our own `avatars`
 * bucket at {user_id}/avatar.png — the same object an uploaded photo would
 * occupy — and profiles.avatar_url is pointed at Supabase. Nothing at read
 * time ever touches DiceBear.
 *
 * Style choice mirrors flutter_app/lib/core/utils/dicebear_avatar.dart: CC0
 * styles only, so no attribution is owed. Keep the two in step.
 *
 * Never overwrites an existing avatar. That is both the intended behaviour
 * (a user's chosen face is theirs) and the safety property that makes this
 * endpoint dull to abuse: the worst a forged call can do is give an
 * avatar-less user a random face.
 */

import { getCronSecret } from "../_shared/env.ts";
import { emptyResponse, jsonResponse } from "../_shared/http.ts";
import { getServiceClient } from "../_shared/supabase.ts";

/** Pinned major — a bump redraws every avatar minted after it. */
const API_VERSION = "10.x";
const DEFAULT_STYLE = "notionists";
/**
 * Sent as REPEATED query params, never comma-joined. DiceBear's nodes
 * disagree about a comma-joined value — some parse it as a list, others
 * validate it against a single-hex pattern and answer 400 — so the joined
 * form fails for a random subset of requests. Mirrors the client helper.
 */
const BACKGROUND_COLORS = ["b6e3f4", "c0aede", "d1d4f9", "ffd5dc", "ffdfbf"];

/** CC0 1.0 styles only — mirrors kDicebearStyles on the client. */
const ALLOWED_STYLES = new Set([
  "notionists",
  "open-peeps",
  "thumbs",
  "pixel-art",
  "shapes",
  "marbles",
]);

const BUCKET = "avatars";

function isCronAuthorised(request: Request): boolean {
  const secret = getCronSecret();
  if (!secret) return true;
  return request.headers.get("x-cron-secret") === secret;
}

function dicebearPngUrl(style: string, seed: string): string {
  const query = new URLSearchParams({ seed, size: "256" });
  for (const color of BACKGROUND_COLORS) {
    query.append("backgroundColor", color);
  }
  return `https://api.dicebear.com/${API_VERSION}/${style}/png?${query}`;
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

  const body = await request.json().catch(() => ({}));
  const userId = typeof body.user_id === "string" ? body.user_id.trim() : "";
  if (!userId) {
    return jsonResponse(request, { error: "`user_id` is required" }, { status: 400 });
  }

  const requestedStyle = typeof body.style === "string" ? body.style.trim() : "";
  const style = ALLOWED_STYLES.has(requestedStyle) ? requestedStyle : DEFAULT_STYLE;
  // Seeding on the user id keeps the face reproducible for a given account.
  const seed = typeof body.seed === "string" && body.seed.trim() ? body.seed.trim() : userId;

  const supabase = getServiceClient();

  const { data: profile, error: profileError } = await supabase
    .from("profiles")
    .select("id, avatar_url")
    .eq("id", userId)
    .maybeSingle();

  if (profileError) {
    return jsonResponse(request, { error: "Could not load profile" }, { status: 500 });
  }
  if (!profile) {
    return jsonResponse(request, { error: "No such profile" }, { status: 404 });
  }
  if (profile.avatar_url) {
    return jsonResponse(request, { ok: true, skipped: true, reason: "has_avatar" });
  }

  // ── Mint ───────────────────────────────────────────────────────────────────
  // DiceBear rate-limits raster output to ~10 req/s per caller and answers 429
  // over that. A backfill sweep will hit it, so retry with backoff rather than
  // leaving the user avatar-less over a burst.
  let bytes: Uint8Array | null = null;
  let lastError = "";

  for (let attempt = 0; attempt < 3; attempt++) {
    if (attempt > 0) {
      await new Promise((resolve) => setTimeout(resolve, 400 * attempt));
    }
    try {
      const response = await fetch(dicebearPngUrl(style, seed), {
        signal: AbortSignal.timeout(15000),
      });
      if (response.ok) {
        bytes = new Uint8Array(await response.arrayBuffer());
        break;
      }
      lastError = `DiceBear responded ${response.status}`;
      // 4xx other than 429 is our bug, not congestion — don't burn retries.
      if (response.status !== 429 && response.status < 500) break;
    } catch (error) {
      lastError = `Could not reach DiceBear: ${error}`;
    }
  }

  if (!bytes || bytes.length === 0) {
    return jsonResponse(request, { error: lastError || "No image" }, { status: 502 });
  }

  // ── Store ──────────────────────────────────────────────────────────────────
  const path = `${userId}/avatar.png`;
  const { error: uploadError } = await supabase.storage
    .from(BUCKET)
    .upload(path, bytes, { contentType: "image/png", upsert: true });

  if (uploadError) {
    return jsonResponse(
      request,
      { error: `Upload failed: ${uploadError.message}` },
      { status: 500 },
    );
  }

  const { data: publicUrlData } = supabase.storage.from(BUCKET).getPublicUrl(path);
  // Same cache-buster the client's uploadAvatar() appends: the object path is
  // reused on every write, so readers need a reason to refetch.
  const url = `${publicUrlData.publicUrl}?v=${Date.now()}`;

  const { error: updateError } = await supabase
    .from("profiles")
    .update({ avatar_url: url })
    .eq("id", userId)
    // Re-check under the write: two triggers racing must not both claim it.
    .is("avatar_url", null);

  if (updateError) {
    return jsonResponse(
      request,
      { error: `Could not save avatar_url: ${updateError.message}` },
      { status: 500 },
    );
  }

  return jsonResponse(request, { ok: true, url, style });
});
