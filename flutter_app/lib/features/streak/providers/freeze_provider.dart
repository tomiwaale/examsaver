import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/notification_service.dart';
import '../../../core/utils/local_date.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/providers/subscription_provider.dart';

// ── Model ─────────────────────────────────────────────────────────────────────

class FreezeState {
  final int freezesTotal; // plan limit (per month); -1 = unlimited, 0 = locked
  final int freezesUsed; // used this calendar month

  /// The day this user's active freeze protects, or null if none is active.
  /// A freeze always covers exactly one day: today if today is the day that
  /// would break the streak, otherwise tomorrow.
  final DateTime? protectedDay;

  const FreezeState({
    required this.freezesTotal,
    required this.freezesUsed,
    this.protectedDay,
  });

  /// True while a freeze is standing — whether it covers today or tomorrow.
  bool get isFrozen => protectedDay != null;

  /// True when the standing freeze covers tomorrow rather than today, which is
  /// what happens when the user activates it on a day they already studied.
  bool get protectsTomorrow {
    final day = protectedDay;
    if (day == null) return false;
    return day.isAfter(dateOnly(DateTime.now()));
  }

  bool get isUnlimited => freezesTotal < 0;

  int get freezesRemaining =>
      isUnlimited ? -1 : (freezesTotal - freezesUsed).clamp(0, 99);

  bool get isLocked => freezesTotal == 0;
  bool get hasFreeze => isUnlimited || freezesRemaining > 0;

  /// True if the user can tap Activate right now (has a freeze, none standing).
  bool get canActivate => hasFreeze && !isFrozen && !isLocked;

  static const locked = FreezeState(
    freezesTotal: 0,
    freezesUsed: 0,
  );
}

// ── Provider ──────────────────────────────────────────────────────────────────

final freezeStateProvider = FutureProvider<FreezeState>((ref) async {
  final userId = ref.watch(currentUserProvider)?.id;
  final sub = ref.watch(subscriptionProvider);

  if (userId == null) return FreezeState.locked;

  final freezesTotal = sub.limits.streakFreezesPerMonth;

  // Free-plan users can never freeze — no DB trip needed
  if (freezesTotal == 0) return FreezeState.locked;

  final sb = Supabase.instance.client;
  final today = dateOnly(DateTime.now());
  final monthStr = localMonthStartString(today);

  final profileRow = await sb
      .from('profiles')
      .select('streak_frozen_until')
      .eq('id', userId)
      .single();

  final usageRow = await sb
      .from('usage_tracking')
      .select('streak_freezes_used')
      .eq('user_id', userId)
      .eq('month', monthStr)
      .maybeSingle();

  // A freeze only counts while the day it protects is still ahead of us.
  // Anything older has already been spent (or expired unused) server-side.
  final frozenUntilStr = profileRow['streak_frozen_until'] as String?;
  final parsed =
      frozenUntilStr == null ? null : DateTime.tryParse(frozenUntilStr);
  final protectedDay = parsed == null || dateOnly(parsed).isBefore(today)
      ? null
      : dateOnly(parsed);

  final freezesUsed =
      usageRow == null ? 0 : (usageRow['streak_freezes_used'] as int? ?? 0);

  return FreezeState(
    freezesTotal: freezesTotal,
    freezesUsed: freezesUsed,
    protectedDay: protectedDay,
  );
});

// ── Action ────────────────────────────────────────────────────────────────────

/// Thrown when a freeze would protect nothing, so the user's monthly quota is
/// left untouched. [reason] is the server's verdict.
class StreakNotProtectableException implements Exception {
  final String reason;

  const StreakNotProtectableException(this.reason);

  @override
  String toString() => switch (reason) {
        'no_streak' =>
          'You don\'t have a streak going yet — study today to start one, '
              'and save your freeze for when it counts.',
        _ => 'This streak has been broken for more than a day, so a freeze '
            'can no longer bring it back.',
      };
}

/// The outcome of activating a freeze, for the confirmation copy.
class FreezeResult {
  /// The day the freeze protects.
  final DateTime protectedDay;

  /// True when a freeze was already standing for that day (nothing was spent).
  final bool alreadyActive;

  /// Set when the freeze pulled back a streak that was zeroed earlier today.
  final int? restoredStreak;

  const FreezeResult({
    required this.protectedDay,
    required this.alreadyActive,
    this.restoredStreak,
  });

  bool get protectsToday => !protectedDay.isAfter(dateOnly(DateTime.now()));
}

/// Activates a streak freeze over the next day actually at risk.
///
/// The server decides which day that is: today if today would break the
/// streak, tomorrow if the user has already studied today, or yesterday if the
/// streak was zeroed on this app open and can still be rescued.
Future<FreezeResult> activateFreeze(WidgetRef ref) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) throw const StreakNotProtectableException('no_streak');

  final today = dateOnly(DateTime.now());

  final raw = await Supabase.instance.client.rpc(
    'increment_streak_freeze',
    params: {
      'p_user_id': userId,
      'p_month': localMonthStartString(today),
      'p_today': localDateString(today),
    },
  );

  final result = (raw as Map?)?.cast<String, dynamic>() ?? const {};
  if (result['ok'] != true) {
    throw StreakNotProtectableException(
        result['reason'] as String? ?? 'streak_already_broken');
  }

  final protectedDay =
      DateTime.tryParse(result['protected_day'] as String? ?? '') ?? today;

  await NotificationService.onFreezeActivated();
  ref.invalidate(freezeStateProvider);

  return FreezeResult(
    protectedDay: dateOnly(protectedDay),
    alreadyActive: result['already_active'] == true,
    restoredStreak: result['restored_streak'] as int?,
  );
}
