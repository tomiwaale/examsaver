-- ============================================================
-- Migration 065: Storage bucket for push-notification images
--
-- FCM requires the `image` field to be a publicly reachable
-- HTTPS URL — it fetches the bytes itself at delivery time and
-- never sees the admin's session. So the bucket is public-read,
-- and writes are restricted to admins.
--
-- Files are stored flat as notification-images/{timestamp}-{rand}.{ext}
-- (no per-user folder, unlike `avatars` in migration 035) because
-- these assets belong to the broadcast, not to the admin who
-- happened to upload them.
-- ============================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'notification-images',
  'notification-images',
  true,
  5242880,  -- 5 MB hard cap; the UI warns above ~1 MB (see below)
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE
  SET public             = EXCLUDED.public,
      file_size_limit    = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;

-- ── Admin-only writes ────────────────────────────────────────────────────────

DROP POLICY IF EXISTS "Admins can upload notification images" ON storage.objects;
CREATE POLICY "Admins can upload notification images"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'notification-images'
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = auth.uid() AND p.role = 'admin'
    )
  );

DROP POLICY IF EXISTS "Admins can update notification images" ON storage.objects;
CREATE POLICY "Admins can update notification images"
  ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'notification-images'
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = auth.uid() AND p.role = 'admin'
    )
  );

DROP POLICY IF EXISTS "Admins can delete notification images" ON storage.objects;
CREATE POLICY "Admins can delete notification images"
  ON storage.objects FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'notification-images'
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = auth.uid() AND p.role = 'admin'
    )
  );

-- ── Public read — required by FCM's image fetcher ────────────────────────────

DROP POLICY IF EXISTS "Notification images are publicly readable" ON storage.objects;
CREATE POLICY "Notification images are publicly readable"
  ON storage.objects FOR SELECT
  TO public
  USING (bucket_id = 'notification-images');
