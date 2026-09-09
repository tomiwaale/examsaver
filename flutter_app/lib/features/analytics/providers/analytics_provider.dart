import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/local_date.dart';
import '../../auth/providers/auth_provider.dart';

class AnalyticsData {
  final int totalCardsReviewed;
  final List<int> last7DaysCounts;
  final Map<String, int> ratingCounts;
  final int currentStreak;
  final int totalXp;
  final int totalMaterials;
  final int uploadsUsedThisMonth;
  final double accuracy;

  const AnalyticsData({
    required this.totalCardsReviewed,
    required this.last7DaysCounts,
    required this.ratingCounts,
    required this.currentStreak,
    required this.totalXp,
    required this.totalMaterials,
    required this.uploadsUsedThisMonth,
    required this.accuracy,
  });

  static const empty = AnalyticsData(
    totalCardsReviewed: 0,
    last7DaysCounts: [0, 0, 0, 0, 0, 0, 0],
    ratingCounts: {'again': 0, 'hard': 0, 'good': 0, 'easy': 0},
    currentStreak: 0,
    totalXp: 0,
    totalMaterials: 0,
    uploadsUsedThisMonth: 0,
    accuracy: 0.0,
  );
}

final analyticsProvider = FutureProvider<AnalyticsData>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return AnalyticsData.empty;

  final sb = Supabase.instance.client;
  final userId = user.id;
  final now = DateTime.now();
  final sevenDaysAgo = now.subtract(const Duration(days: 7)).toIso8601String();
  final monthStart = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';

  // Parallel fetch
  final reviewList = await sb
      .from('card_review_events')
      .select('reviewed_at, rating')
      .eq('user_id', userId)
      .gte('reviewed_at', sevenDaysAgo);

  final profile =
      await sb.from('profiles').select('streak, xp').eq('id', userId).single();

  final materials =
      await sb.from('materials').select('id').eq('user_id', userId);

  // Monthly usage
  final usage = await sb
      .from('usage_tracking')
      .select('uploads_used')
      .eq('user_id', userId)
      .eq('month', monthStart)
      .maybeSingle();

  // Process reviews
  final ratingCounts = {'again': 0, 'hard': 0, 'good': 0, 'easy': 0};
  final last7Days = List.filled(7, 0);

  for (final r in reviewList) {
    final rating = r['rating'] as String? ?? 'again';
    if (ratingCounts.containsKey(rating)) {
      ratingCounts[rating] = ratingCounts[rating]! + 1;
    }
    final dt = DateTime.parse(r['reviewed_at'] as String).toLocal();
    final daysAgo = DateTime.now().difference(dt).inDays;
    if (daysAgo >= 0 && daysAgo < 7) {
      last7Days[6 - daysAgo]++;
    }
  }

  final total = reviewList.length;
  final good = (ratingCounts['good'] ?? 0) + (ratingCounts['easy'] ?? 0);
  final accuracy = total > 0 ? good / total : 0.0;

  return AnalyticsData(
    totalCardsReviewed: total,
    last7DaysCounts: last7Days,
    ratingCounts: ratingCounts,
    currentStreak: (profile['streak'] as int?) ?? 0,
    totalXp: (profile['xp'] as int?) ?? 0,
    totalMaterials: materials.length,
    uploadsUsedThisMonth: (usage?['uploads_used'] as int?) ?? 0,
    accuracy: accuracy,
  );
});

// ── Streak Freeze ─────────────────────────────────────────────────────────────

class StreakFreezeState {
  final int freezesUsedThisMonth;
  final bool isFrozenToday;

  const StreakFreezeState({
    required this.freezesUsedThisMonth,
    required this.isFrozenToday,
  });
}

final streakFreezeProvider = FutureProvider<StreakFreezeState>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) {
    return const StreakFreezeState(
        freezesUsedThisMonth: 0, isFrozenToday: false);
  }

  final sb = Supabase.instance.client;
  final today = dateOnly(DateTime.now());
  final monthStart = localMonthStartString(today);

  final usage = await sb
      .from('usage_tracking')
      .select('streak_freezes_used')
      .eq('user_id', user.id)
      .eq('month', monthStart)
      .maybeSingle();

  final profile = await sb
      .from('profiles')
      .select('streak_frozen_until')
      .eq('id', user.id)
      .single();
  // A freeze covers today or tomorrow; anything earlier is already spent.
  final frozenUntil = profile['streak_frozen_until'] as String?;
  final parsed = frozenUntil == null ? null : DateTime.tryParse(frozenUntil);

  return StreakFreezeState(
    freezesUsedThisMonth: (usage?['streak_freezes_used'] as int?) ?? 0,
    isFrozenToday: parsed != null && !dateOnly(parsed).isBefore(today),
  );
});
