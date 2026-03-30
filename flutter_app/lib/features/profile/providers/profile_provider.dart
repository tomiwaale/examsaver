import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  const ProfileStats({
    required this.streak,
    required this.xp,
    required this.materialsCount,
    this.username,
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

/// Updates the current user's username. Throws if already taken or invalid.
Future<void> updateUsername(String username, WidgetRef ref) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;
  await Supabase.instance.client
      .from('profiles')
      .update({'username': username.trim().toLowerCase()})
      .eq('id', me.id);
  ref.invalidate(profileStatsProvider);
}

final profileStatsProvider = FutureProvider<ProfileStats>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return ProfileStats.empty;

  final profileResp = await Supabase.instance.client
      .from('profiles')
      .select('streak, xp, username')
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
  );
});
