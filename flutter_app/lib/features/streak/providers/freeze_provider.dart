import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/notification_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/providers/subscription_provider.dart';

// ── Model ─────────────────────────────────────────────────────────────────────

class FreezeState {
  final int freezesTotal; // plan limit (per month); -1 = unlimited, 0 = locked
  final int freezesUsed; // used this calendar month
  final bool isFrozenToday; // streak_frozen_until >= today

  const FreezeState({
    required this.freezesTotal,
    required this.freezesUsed,
    required this.isFrozenToday,
  });

  bool get isUnlimited => freezesTotal < 0;

  int get freezesRemaining =>
      isUnlimited ? -1 : (freezesTotal - freezesUsed).clamp(0, 99);

  bool get isLocked => freezesTotal == 0;
  bool get hasFreeze => isUnlimited || freezesRemaining > 0;

  /// True if the user can tap Activate right now (has a freeze, not already frozen today).
  bool get canActivate => hasFreeze && !isFrozenToday && !isLocked;

  static const locked = FreezeState(
    freezesTotal: 0,
    freezesUsed: 0,
    isFrozenToday: false,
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
  final now = DateTime.now();
  final monthStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';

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

  // Determine if today is already frozen
  final frozenUntilStr = profileRow['streak_frozen_until'] as String?;
  final frozenUntil =
      frozenUntilStr == null ? null : DateTime.tryParse(frozenUntilStr);
  final isFrozenToday = frozenUntil != null &&
      frozenUntil.year == now.year &&
      frozenUntil.month == now.month &&
      frozenUntil.day >= now.day;

  final freezesUsed =
      usageRow == null ? 0 : (usageRow['streak_freezes_used'] as int? ?? 0);

  return FreezeState(
    freezesTotal: freezesTotal,
    freezesUsed: freezesUsed,
    isFrozenToday: isFrozenToday,
  );
});

// ── Action ────────────────────────────────────────────────────────────────────

/// Activates a streak freeze for today.
/// Calls the DB RPC, fires haptic + notification, then refreshes the provider.
Future<void> activateFreeze(WidgetRef ref) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return;

  final now = DateTime.now();
  final monthStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';

  await Supabase.instance.client.rpc(
    'increment_streak_freeze',
    params: {
      'p_user_id': userId,
      'p_month': monthStr,
    },
  );

  await NotificationService.onFreezeActivated();
  ref.invalidate(freezeStateProvider);
}
