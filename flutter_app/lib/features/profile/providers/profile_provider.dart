import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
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
    final details = '${error.message} ${error.error ?? ''}'.toLowerCase();
    if (error.statusCode == '404' &&
        (details.contains('bucket') || details.contains('invalid request'))) {
      throw const AvatarUploadException(
        'Photo upload is unavailable right now because avatar storage is not set up yet.',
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
