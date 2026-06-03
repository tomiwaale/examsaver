import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/haptic_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/badge_model.dart';
import '../widgets/badge_earned_dialog.dart';

// ── Load earned badges for the current user ───────────────────────────────────

final achievementsProvider = FutureProvider<List<UserBadge>>((ref) async {
  final userId = ref.watch(currentUserProvider)?.id;
  if (userId == null) return [];

  final rows = await Supabase.instance.client
      .from('user_achievements')
      .select('badge_id, earned_at')
      .eq('user_id', userId)
      .order('earned_at', ascending: true);

  return (rows as List)
      .map((r) => UserBadge(
            badgeId: r['badge_id'] as String,
            earnedAt: DateTime.parse(r['earned_at'] as String),
          ))
      .toList();
});

// ── Award a badge (no-op if already earned). Shows celebration if newly won. ──

Future<void> awardBadgeIfNew(
  String badgeId, {
  required BuildContext context,
  required WidgetRef ref,
}) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return;

  try {
    final result = await Supabase.instance.client
        .from('user_achievements')
        .insert({'user_id': userId, 'badge_id': badgeId})
        .select('id')
        .maybeSingle();

    if (result != null) {
      ref.invalidate(achievementsProvider);
      await HapticService.streakMilestone();
      if (context.mounted) {
        final def = allBadges.firstWhere((b) => b.id == badgeId,
            orElse: () => allBadges.first);
        await showBadgeEarnedDialog(context: context, badge: def);
      }
    }
    // null result = conflict (already earned) — silently skip
  } catch (_) {}
}

// ── Check streak badges after update_streak() ────────────────────────────────

Future<void> checkStreakBadges(
  int newStreak, {
  required BuildContext context,
  required WidgetRef ref,
}) async {
  if (newStreak >= 30 && context.mounted) {
    await awardBadgeIfNew(BadgeId.streak30, context: context, ref: ref);
  }
  if (newStreak >= 7 && context.mounted) {
    await awardBadgeIfNew(BadgeId.streak7, context: context, ref: ref);
  }
}

// ── Check 100 Cards Mastered badge ───────────────────────────────────────────

Future<void> checkCardsMasteredBadge({
  required BuildContext context,
  required WidgetRef ref,
}) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return;

  try {
    final rows = await Supabase.instance.client
        .from('question_mastery')
        .select('id')
        .eq('user_id', userId)
        .gte('consecutive_correct', 1);

    if ((rows as List).length >= 100 && context.mounted) {
      await awardBadgeIfNew(BadgeId.cards100, context: context, ref: ref);
    }
  } catch (_) {}
}
