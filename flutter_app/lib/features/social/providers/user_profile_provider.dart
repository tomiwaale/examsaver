import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';

// ── Models ────────────────────────────────────────────────────────────────────

class UserProfileData {
  final String id;
  final String displayName;
  final int streak;
  final int xp;
  final int followerCount;
  final int followingCount;
  final bool isFollowing;
  final String? bio;
  final String? avatarUrl;
  final String? school;
  final String? courseOfStudy;

  const UserProfileData({
    required this.id,
    required this.displayName,
    required this.streak,
    required this.xp,
    required this.followerCount,
    required this.followingCount,
    required this.isFollowing,
    this.bio,
    this.avatarUrl,
    this.school,
    this.courseOfStudy,
  });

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

/// One line of someone else's activity.
///
/// Deliberately carries no `metadata`: the activity rows store the title of the
/// material or study set the action happened on, and that is nobody else's
/// business — what you are reading, revising or uploading can give away a
/// course, an employer or a diagnosis. Followers see *that* you studied, never
/// *what*. The title is left in the database and never requested here, so it
/// cannot leak through a widget that forgets to hide it.
class UserActivityItem {
  final String type;
  final DateTime createdAt;

  const UserActivityItem({
    required this.type,
    required this.createdAt,
  });

  factory UserActivityItem.fromJson(Map<String, dynamic> j) =>
      UserActivityItem(
        type: j['type'] as String,
        createdAt: DateTime.parse(j['created_at'] as String),
      );
}

// ── Providers ─────────────────────────────────────────────────────────────────

final userProfileDataProvider =
    FutureProvider.family<UserProfileData?, String>((ref, userId) async {
  final me = ref.watch(currentUserProvider);

  final client = Supabase.instance.client;

  // Fetch profile
  final profileResp = await client
      .from('profiles')
      .select('id, display_name, streak, xp, bio, avatar_url, school, course_of_study')
      .eq('id', userId)
      .single();

  // Follower count (people following this user)
  final followersResp = await client
      .from('follows')
      .select('follower_id')
      .eq('following_id', userId);

  // Following count (people this user follows)
  final followingResp = await client
      .from('follows')
      .select('following_id')
      .eq('follower_id', userId);

  // Is current user already following?
  bool isFollowing = false;
  if (me != null) {
    final checkResp = await client
        .from('follows')
        .select('follower_id')
        .eq('follower_id', me.id)
        .eq('following_id', userId);
    isFollowing = (checkResp as List).isNotEmpty;
  }

  return UserProfileData(
    id: profileResp['id'] as String,
    displayName: profileResp['display_name'] as String,
    streak: (profileResp['streak'] as int?) ?? 0,
    xp: (profileResp['xp'] as int?) ?? 0,
    followerCount: (followersResp as List).length,
    followingCount: (followingResp as List).length,
    isFollowing: isFollowing,
    bio: profileResp['bio'] as String?,
    avatarUrl: profileResp['avatar_url'] as String?,
    school: profileResp['school'] as String?,
    courseOfStudy: profileResp['course_of_study'] as String?,
  );
});

final userActivityProvider =
    FutureProvider.family<List<UserActivityItem>, String>((ref, userId) async {
  final resp = await Supabase.instance.client
      .from('activity_feed')
      .select('type, created_at')
      .eq('user_id', userId)
      .order('created_at', ascending: false)
      .limit(10);
  return (resp as List)
      .map((e) =>
          UserActivityItem.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
});
