import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/notification_service.dart';
import '../../../core/utils/local_date.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../home/providers/home_provider.dart';

// ── Model ─────────────────────────────────────────────────────────────────────

/// What `streak_restore_status()` knows about the last streak this user lost.
///
/// A freeze protects a streak that is still alive. A restore buys back one that
/// is already gone — a different question, so it gets its own provider rather
/// than another field on [FreezeState].
class RestoreState {
  /// Plan allowance per calendar month. 0 = locked, -1 = unlimited.
  final int allowance;
  final int used;

  /// -1 when unlimited.
  final int remaining;

  /// The streak that was lost, or null if there is nothing on offer.
  final int? lostStreak;

  /// The day the loss was recorded — the day the user was told about it.
  final DateTime? lostAt;

  /// Last day the offer stands. After this, the chain is gone for good.
  final DateTime? expiresOn;

  /// What the streak would read after restoring: the old chain plus whatever
  /// has been rebuilt since the break.
  final int? restoredTo;

  final int currentStreak;

  /// True only when the server would accept a restore right now.
  final bool canRestore;

  /// Why not, when [canRestore] is false. Null when it is true.
  final String? reason;

  /// True when a streak freeze would rescue this same break. The freeze is the
  /// cheaper tool and comes out of a different allowance, so the sheet offers
  /// it first rather than selling a restore on top of it.
  final bool freezeWouldCover;

  const RestoreState({
    required this.allowance,
    required this.used,
    required this.remaining,
    required this.currentStreak,
    required this.canRestore,
    this.freezeWouldCover = false,
    this.lostStreak,
    this.lostAt,
    this.expiresOn,
    this.restoredTo,
    this.reason,
  });

  bool get isUnlimited => allowance < 0;
  bool get isLocked => allowance == 0;

  /// True when a streak is genuinely waiting to be bought back — whether or not
  /// this user's plan lets them do it. This is what decides whether the home
  /// screen shows the offer at all: a locked user still sees it, and taps
  /// through to the paywall.
  bool get hasOffer =>
      (lostStreak ?? 0) > 0 && reason != 'restore_window_passed';

  /// Whole days left to decide, counting today. 0 once the window has passed.
  int get daysLeft {
    final expiry = expiresOn;
    if (expiry == null) return 0;
    return expiry.difference(dateOnly(DateTime.now())).inDays + 1;
  }

  /// Parses `streak_restore_status()`. Every field is read defensively: an app
  /// build can reach a database that has not run migration 101 yet, and the
  /// honest answer there is "nothing on offer", not a crash on the home screen.
  factory RestoreState.fromJson(Map<String, dynamic> j) {
    DateTime? day(String key) {
      final value = j[key] as String?;
      final parsed = value == null ? null : DateTime.tryParse(value);
      return parsed == null ? null : dateOnly(parsed);
    }

    return RestoreState(
      allowance: j['allowance'] as int? ?? 0,
      used: j['used'] as int? ?? 0,
      remaining: j['remaining'] as int? ?? 0,
      currentStreak: j['current_streak'] as int? ?? 0,
      canRestore: j['can_restore'] == true,
      lostStreak: j['lost_streak'] as int?,
      lostAt: day('lost_at'),
      expiresOn: day('expires_on'),
      restoredTo: j['restored_to'] as int?,
      reason: j['reason'] as String?,
      freezeWouldCover: j['freeze_would_cover'] == true,
    );
  }

  static const empty = RestoreState(
    allowance: 0,
    used: 0,
    remaining: 0,
    currentStreak: 0,
    canRestore: false,
    reason: 'nothing_to_restore',
  );
}

// ── Provider ──────────────────────────────────────────────────────────────────

/// One RPC round trip. Unlike [freezeStateProvider] this does not short-circuit
/// on a free plan: a free user with a lost streak should still see the offer —
/// that is the moment the upgrade means something.
final restoreStateProvider = FutureProvider<RestoreState>((ref) async {
  final userId = ref.watch(currentUserProvider)?.id;
  if (userId == null) return RestoreState.empty;

  // Re-read whenever the plan changes, so restoring straight from the paywall
  // does not leave the sheet still saying "locked".
  ref.watch(subscriptionProvider);

  // Sequenced behind the home stats on purpose: check_streak_reset() is what
  // records the loss, and it runs in there. Reading profiles first would race
  // it and hide the offer until the next refresh — on exactly the app open
  // where the user was told their streak was gone.
  await ref.watch(homeStatsProvider.future);

  final raw = await Supabase.instance.client.rpc(
    'streak_restore_status',
    params: {
      'p_user_id': userId,
      'p_today': localDateString(DateTime.now()),
    },
  );

  return RestoreState.fromJson(
    (raw as Map?)?.cast<String, dynamic>() ?? const {},
  );
});

// ── Action ────────────────────────────────────────────────────────────────────

/// Thrown when the server declines a restore. Nothing is spent.
class StreakNotRestorableException implements Exception {
  final String reason;

  const StreakNotRestorableException(this.reason);

  @override
  String toString() => switch (reason) {
        'nothing_to_restore' =>
          "You don't have a broken streak to bring back right now.",
        'restore_window_passed' =>
          'That streak broke more than 48 hours ago, so it can no longer be '
              'restored. Today is day one of the next one.',
        'restore_locked' =>
          'Restoring a streak is part of the paid plans. Upgrade to bring '
              'this one back.',
        'no_restores_left' =>
          "You've used all of this month's streak restores. Your allowance "
              'resets on the 1st.',
        'forbidden' => 'You can only restore your own streak.',
        _ => "That streak couldn't be restored. Please try again.",
      };
}

/// The outcome of a successful restore, for the confirmation copy.
class RestoreResult {
  /// What the streak reads now.
  final int restoredStreak;

  /// The chain that was bought back.
  final int lostStreak;

  /// Days already rebuilt since the break, folded into [restoredStreak].
  final int keptStreak;

  /// Restores left this month. -1 when unlimited.
  final int remaining;

  /// True while today's session is still outstanding. A restored streak is
  /// continuous but not safe: skip today and it breaks again tonight.
  final bool needsStudyToday;

  const RestoreResult({
    required this.restoredStreak,
    required this.lostStreak,
    required this.keptStreak,
    required this.remaining,
    required this.needsStudyToday,
  });

  factory RestoreResult.fromJson(Map<String, dynamic> j) {
    final restored = j['restored_streak'] as int? ?? 0;
    return RestoreResult(
      restoredStreak: restored,
      lostStreak: j['lost_streak'] as int? ?? restored,
      keptStreak: j['kept_streak'] as int? ?? 0,
      remaining: j['remaining'] as int? ?? 0,
      needsStudyToday: j['needs_study_today'] == true,
    );
  }
}

/// Buys back the most recently lost streak, spending one monthly restore.
///
/// The server owns every rule — the 48-hour window, the plan allowance, the
/// arithmetic — and refuses before spending anything, so a refusal here costs
/// the user nothing.
Future<RestoreResult> restoreStreak(WidgetRef ref) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) {
    throw const StreakNotRestorableException('nothing_to_restore');
  }

  final raw = await Supabase.instance.client.rpc(
    'restore_streak',
    params: {
      'p_user_id': userId,
      'p_today': localDateString(DateTime.now()),
    },
  );

  final j = (raw as Map?)?.cast<String, dynamic>() ?? const {};
  if (j['ok'] != true) {
    throw StreakNotRestorableException(
        j['reason'] as String? ?? 'nothing_to_restore');
  }

  final result = RestoreResult.fromJson(j);
  await NotificationService.onStreakRestored(result.restoredStreak);

  ref.invalidate(restoreStateProvider);
  ref.invalidate(homeStatsProvider);

  return result;
}
