-- ============================================================
-- Migration 094: Repair the `avatars` bucket RLS policies.
--
-- Symptom (2026-09-10): every client-side avatar write failed.
-- The app reported only "Photo upload failed right now."; the
-- server was actually answering
--
--   403 {"message":"new row violates row-level security policy",
--        "code":"AccessDenied"}
--
-- reproduced with a real user's own JWT writing to its OWN
-- folder (avatars/<auth.uid()>/avatar.png). That is the error
-- Postgres gives when NO policy grants the write — not when a
-- predicate evaluates false. So the four policies 035 declared
-- are not in force on the live project, even though 035 is
-- recorded as applied (dropped by hand from the dashboard at
-- some point, most likely).
--
-- Evidence it had never worked: before today not one of the 61
-- profiles had a non-null avatar_url. Photo upload has been
-- broken for the entire life of the feature, and the generated
-- avatars only landed because the edge function writes with the
-- service role, which bypasses RLS.
--
-- 035's statements are restated here rather than edited in
-- place, so the fix is recorded as its own applied migration
-- instead of silently changing history.
--
-- One behavioural change beyond re-creating them: UPDATE now
-- carries an explicit WITH CHECK. Every user's avatar.png now
-- EXISTS (migration 093's backfill wrote one for all of them),
-- so a client save is an upsert over an existing object rather
-- than a fresh insert. Postgres runs INSERT ... ON CONFLICT DO
-- UPDATE through the UPDATE policy's WITH CHECK, which defaults
-- to the USING expression when omitted; spelling it out keeps
-- that path from depending on that default.
-- ============================================================

-- ── Writes: confined to the caller's own {user_id}/ folder ───────────────────

DROP POLICY IF EXISTS "Users can upload own avatar" ON storage.objects;
CREATE POLICY "Users can upload own avatar"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

DROP POLICY IF EXISTS "Users can update own avatar" ON storage.objects;
CREATE POLICY "Users can update own avatar"
  ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

DROP POLICY IF EXISTS "Users can delete own avatar" ON storage.objects;
CREATE POLICY "Users can delete own avatar"
  ON storage.objects FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

-- ── Public read — avatars appear in emails and on the home widget ────────────

DROP POLICY IF EXISTS "Avatars are publicly readable" ON storage.objects;
CREATE POLICY "Avatars are publicly readable"
  ON storage.objects FOR SELECT
  TO public
  USING (bucket_id = 'avatars');

-- ── The bucket itself, in case that went too ─────────────────────────────────
-- 035 used ON CONFLICT DO NOTHING, which would leave a hand-edited bucket as
-- it found it. Assert the settings the app relies on: public read, 5 MB cap,
-- and image/png in the mime allow-list (the generated avatars are PNG).

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'avatars',
  'avatars',
  true,
  5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/gif']
)
ON CONFLICT (id) DO UPDATE
  SET public             = EXCLUDED.public,
      file_size_limit    = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;
