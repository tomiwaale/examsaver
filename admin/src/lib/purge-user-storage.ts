import type { SupabaseClient } from "@supabase/supabase-js";

/**
 * Storage buckets whose objects are namespaced by user id.
 *
 * Both use a flat `{user_id}/{filename}` layout:
 *   - avatars   — `{user_id}/{filename}`     (migration 035)
 *   - documents — `{user_id}/{material_id}{ext}` (backend/app/api/routes/documents.py)
 *
 * `notification-images` is deliberately absent: those assets are stored flat
 * and belong to the broadcast, not to the admin who uploaded them (migration 065).
 */
const USER_SCOPED_BUCKETS = ["avatars", "documents"] as const;

const PAGE_SIZE = 100;

export interface PurgeResult {
  removed: number;
  errors: string[];
}

/**
 * Best-effort removal of a user's files after their account is deleted.
 *
 * Deleting an auth user cascades through Postgres but leaves storage objects
 * untouched, so they have to be swept explicitly. Callers should run this
 * *after* the account deletion succeeds: orphaned files are recoverable noise,
 * whereas purging files for an account that then fails to delete is real data
 * loss on a live account.
 *
 * Never throws — failures are returned for the caller to log.
 */
export async function purgeUserStorage(
  adminClient: SupabaseClient,
  userId: string
): Promise<PurgeResult> {
  const result: PurgeResult = { removed: 0, errors: [] };

  for (const bucket of USER_SCOPED_BUCKETS) {
    try {
      const paths: string[] = [];

      // list() caps at PAGE_SIZE per call, so page until a short page comes back.
      for (let offset = 0; ; offset += PAGE_SIZE) {
        const { data, error } = await adminClient.storage
          .from(bucket)
          .list(userId, { limit: PAGE_SIZE, offset });

        if (error) {
          result.errors.push(`${bucket}: list failed — ${error.message}`);
          break;
        }
        if (!data || data.length === 0) break;

        // Entries without an id are folders, not objects; remove() ignores them.
        paths.push(...data.filter((o) => o.id).map((o) => `${userId}/${o.name}`));

        if (data.length < PAGE_SIZE) break;
      }

      for (let i = 0; i < paths.length; i += PAGE_SIZE) {
        const batch = paths.slice(i, i + PAGE_SIZE);
        const { error } = await adminClient.storage.from(bucket).remove(batch);

        if (error) {
          result.errors.push(`${bucket}: remove failed — ${error.message}`);
        } else {
          result.removed += batch.length;
        }
      }
    } catch (err) {
      const message = err instanceof Error ? err.message : "Unknown error";
      result.errors.push(`${bucket}: ${message}`);
    }
  }

  return result;
}
