import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/dicebear_avatar.dart';
import '../../auth/providers/auth_provider.dart';

// ── Weekly activity ───────────────────────────────────────────────────────────

/// Number of card reviews per day for the last 7 days (Mon → Sun of this week).
/// Index 0 = Monday, 6 = Sunday.
final weeklyActivityProvider = FutureProvider<List<int>>((ref) async {
  final userId = ref.watch(currentUserProvider)?.id;
  if (userId == null) return List.filled(7, 0);

  // Inclusive window: Monday 00:00 → today 23:59
  final now = DateTime.now();
  final weekStart = now.subtract(Duration(days: now.weekday - 1));
  final from = DateTime(weekStart.year, weekStart.month, weekStart.day);

  final rows = await Supabase.instance.client
      .from('card_review_events')
      .select('reviewed_at')
      .eq('user_id', userId)
      .gte('reviewed_at', from.toIso8601String());

  final counts = List.filled(7, 0);
  for (final row in rows as List) {
    final dt = DateTime.parse(row['reviewed_at'] as String).toLocal();
    final dayIndex = dt.weekday - 1; // 0=Mon … 6=Sun
    if (dayIndex >= 0 && dayIndex < 7) counts[dayIndex]++;
  }
  return counts;
});

class ProfileStats {
  final int streak;
  final int xp;
  final int materialsCount;
  final String? username;
  final String? bio;
  final String? avatarUrl;
  final String? school;
  final String? courseOfStudy;

  const ProfileStats({
    required this.streak,
    required this.xp,
    required this.materialsCount,
    this.username,
    this.bio,
    this.avatarUrl,
    this.school,
    this.courseOfStudy,
  });

  static const empty = ProfileStats(streak: 0, xp: 0, materialsCount: 0);

  String get xpFormatted {
    if (xp >= 1000) {
      final k = xp / 1000;
      return k == k.roundToDouble()
          ? '${k.toInt()}K'
          : '${k.toStringAsFixed(1)}K';
    }
    return '$xp';
  }
}

class AvatarUploadException implements Exception {
  final String message;

  const AvatarUploadException(this.message);

  @override
  String toString() => message;
}

/// Updates the current user's username. Throws if already taken or invalid.
Future<void> updateUsername(String username, WidgetRef ref) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;
  await Supabase.instance.client
      .from('profiles')
      .update({'username': username.trim().toLowerCase()}).eq('id', me.id);
  ref.invalidate(profileStatsProvider);
}

/// Updates editable profile fields. Pass null to leave a field unchanged.
Future<void> updateProfile({
  required WidgetRef ref,
  String? bio,
  String? school,
  String? courseOfStudy,
  String? avatarUrl,
}) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;

  final updates = <String, dynamic>{
    'updated_at': DateTime.now().toIso8601String(),
  };
  if (bio != null) updates['bio'] = bio.trim().isEmpty ? null : bio.trim();
  if (school != null) {
    updates['school'] = school.trim().isEmpty ? null : school.trim();
  }
  if (courseOfStudy != null) {
    updates['course_of_study'] =
        courseOfStudy.trim().isEmpty ? null : courseOfStudy.trim();
  }
  if (avatarUrl != null) updates['avatar_url'] = avatarUrl;

  await Supabase.instance.client
      .from('profiles')
      .update(updates)
      .eq('id', me.id);

  ref.invalidate(profileStatsProvider);
  // The home hero reads the avatar from its own slim provider, so a new
  // picture only reaches it if this is invalidated too.
  ref.invalidate(currentAvatarUrlProvider);
}

/// Uploads [bytes] as the current user's avatar, returns the public URL.
Future<String> uploadAvatar({
  required String userId,
  required Uint8List bytes,
  required String extension,
}) async {
  final path = '$userId/avatar.$extension';
  final bucket =
      Supabase.instance.client.storage.from(AppConstants.avatarsBucket);

  try {
    await bucket.uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(
        contentType: 'image/$extension',
        upsert: true,
      ),
    );
  } on StorageException catch (error) {
    // Always log what the server actually said. The user-facing strings below
    // are deliberately vague, and that vagueness is why a missing set of
    // storage RLS policies went unnoticed for the whole life of this feature:
    // every upload answered 403 "new row violates row-level security policy"
    // and the app said only "Photo upload failed right now." (see 094).
    debugPrint('[avatar] upload to "$path" failed: '
        'status=${error.statusCode} error=${error.error} msg=${error.message}');

    final details = '${error.message} ${error.error ?? ''}'.toLowerCase();

    // "Invalid Storage request" is NOT the bucket being missing, though it was
    // read that way for a while: storage_client 2.5.0 rewrote every storage URL
    // to the dedicated host (`<ref>.storage.supabase.co`) unconditionally, and
    // that host answers a bare 404 "Invalid Storage request" on a project that
    // does not have it enabled. Nothing server-side could have fixed it — the
    // requests were never arriving. 2.8.0 put the rewrite behind
    // `useNewHostname`, defaulting off, which is why pubspec pins ^2.17.1.
    if (error.statusCode == '404' &&
        details.contains('invalid storage request')) {
      throw const AvatarUploadException(
        'Photo upload could not reach our storage server. Updating the app '
        'usually fixes this.',
      );
    }

    if (error.statusCode == '404' && details.contains('bucket')) {
      throw const AvatarUploadException(
        'Photo upload is unavailable right now because avatar storage is not set up yet.',
      );
    }

    // A policy rejection is a server misconfiguration, not something the user
    // can fix by retrying — say so differently so the two never blur again.
    if (error.statusCode == '403' || details.contains('row-level security')) {
      throw const AvatarUploadException(
        'Photo upload was rejected by the server. This is a configuration '
        'problem on our side, not something you did.',
      );
    }

    throw const AvatarUploadException(
      'Photo upload failed right now.',
    );
  }

  // Reuse the same object path but force clients to refetch after an upsert.
  final publicUrl = bucket.getPublicUrl(path);
  return Uri.parse(publicUrl).replace(queryParameters: {
    'v': DateTime.now().millisecondsSinceEpoch.toString()
  }).toString();
}

/// Mints a DiceBear avatar and stores it as the user's own, returning the
/// public URL.
///
/// The generated PNG lands in the same bucket object as an uploaded photo
/// (`{userId}/avatar.png`), so picking a style and uploading a selfie are the
/// same thing as far as every reader is concerned — and nothing downstream
/// ever fetches from api.dicebear.com. See [dicebearPngUrl].
Future<String> generateDicebearAvatar({
  required String userId,
  required String style,
  required String seed,
}) async {
  final Uint8List bytes;
  try {
    final response = await http
        .get(Uri.parse(dicebearPngUrl(style: style, seed: seed)))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw const AvatarUploadException(
        'Could not create that avatar right now.',
      );
    }
    bytes = response.bodyBytes;
  } on AvatarUploadException {
    rethrow;
  } catch (_) {
    throw const AvatarUploadException(
      'Could not create that avatar right now. Check your connection.',
    );
  }

  return uploadAvatar(userId: userId, bytes: bytes, extension: 'png');
}

/// Just the current user's avatar URL.
///
/// The home hero wants the face and nothing else; [profileStatsProvider] would
/// drag a whole materials count along with it for a 40px circle. Kept beside
/// it so both are invalidated together after a save — see [updateProfile].
final currentAvatarUrlProvider = FutureProvider<String?>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return null;

  final row = await Supabase.instance.client
      .from('profiles')
      .select('avatar_url')
      .eq('id', me.id)
      .maybeSingle();

  return row?['avatar_url'] as String?;
});

final profileStatsProvider = FutureProvider<ProfileStats>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return ProfileStats.empty;

  final profileResp = await Supabase.instance.client
      .from('profiles')
      .select('streak, xp, username, bio, avatar_url, school, course_of_study')
      .eq('id', me.id)
      .single();

  final materialsResp = await Supabase.instance.client
      .from('materials')
      .select('id')
      .eq('user_id', me.id);

  return ProfileStats(
    streak: (profileResp['streak'] as int?) ?? 0,
    xp: (profileResp['xp'] as int?) ?? 0,
    materialsCount: (materialsResp as List).length,
    username: profileResp['username'] as String?,
    bio: profileResp['bio'] as String?,
    avatarUrl: profileResp['avatar_url'] as String?,
    school: profileResp['school'] as String?,
    courseOfStudy: profileResp['course_of_study'] as String?,
  );
});
