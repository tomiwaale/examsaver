import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/core/utils/local_date.dart';
import 'package:examsaver/features/streak/providers/restore_provider.dart';

/// A `streak_restore_status()` payload, with the shape the RPC actually
/// returns. Dates come back as `YYYY-MM-DD` strings, never DateTimes.
Map<String, dynamic> status({
  bool canRestore = true,
  String? reason,
  int allowance = 2,
  int used = 0,
  int remaining = 2,
  int? lostStreak = 23,
  String? lostAt,
  String? expiresOn,
  int? restoredTo,
  int currentStreak = 0,
  bool freezeWouldCover = false,
}) =>
    {
      'can_restore': canRestore,
      'reason': reason,
      'allowance': allowance,
      'used': used,
      'remaining': remaining,
      'lost_streak': lostStreak,
      'lost_at': lostAt,
      'expires_on': expiresOn,
      'restored_to': restoredTo,
      'current_streak': currentStreak,
      'freeze_would_cover': freezeWouldCover,
    };

String dayOffset(int days) =>
    localDateString(dateOnly(DateTime.now()).add(Duration(days: days)));

void main() {
  group('RestoreState.fromJson', () {
    test('reads a live offer', () {
      final state = RestoreState.fromJson(status(
        lostAt: dayOffset(0),
        expiresOn: dayOffset(1),
        restoredTo: 23,
      ));

      expect(state.canRestore, isTrue);
      expect(state.lostStreak, 23);
      expect(state.restoredTo, 23);
      expect(state.remaining, 2);
      expect(state.isLocked, isFalse);
      expect(state.isUnlimited, isFalse);
    });

    // The contract that stops an app build crashing against a database that
    // has not run migration 101 yet: an empty map is a valid "nothing here".
    test('degrades to no offer on an empty payload', () {
      final state = RestoreState.fromJson(const {});

      expect(state.canRestore, isFalse);
      expect(state.hasOffer, isFalse);
      expect(state.lostStreak, isNull);
      expect(state.allowance, 0);
      expect(state.isLocked, isTrue);
      expect(state.daysLeft, 0);
    });

    test('-1 allowance reads as unlimited, not as a number of restores', () {
      final state =
          RestoreState.fromJson(status(allowance: -1, remaining: -1));

      expect(state.isUnlimited, isTrue);
      expect(state.isLocked, isFalse);
    });
  });

  group('hasOffer', () {
    // A locked user must still see the offer — that is the one moment the
    // upgrade means something to them.
    test('a locked plan still has an offer to look at', () {
      final state = RestoreState.fromJson(status(
        canRestore: false,
        reason: 'restore_locked',
        allowance: 0,
        remaining: 0,
        lostAt: dayOffset(0),
        expiresOn: dayOffset(1),
      ));

      expect(state.canRestore, isFalse);
      expect(state.isLocked, isTrue);
      expect(state.hasOffer, isTrue);
    });

    test('a spent monthly allowance still has an offer to explain', () {
      final state = RestoreState.fromJson(status(
        canRestore: false,
        reason: 'no_restores_left',
        used: 2,
        remaining: 0,
        lostAt: dayOffset(0),
        expiresOn: dayOffset(1),
      ));

      expect(state.hasOffer, isTrue);
    });

    // Past the window there is nothing to sell, so the home screen must fall
    // back to the freeze chip rather than dangling a dead offer.
    test('an expired window is not an offer', () {
      final state = RestoreState.fromJson(status(
        canRestore: false,
        reason: 'restore_window_passed',
        lostAt: dayOffset(-4),
        expiresOn: dayOffset(-3),
      ));

      expect(state.hasOffer, isFalse);
    });

    test('no lost streak is not an offer', () {
      final state = RestoreState.fromJson(status(
        canRestore: false,
        reason: 'nothing_to_restore',
        lostStreak: null,
      ));

      expect(state.hasOffer, isFalse);
    });
  });

  group('daysLeft', () {
    // Counting today: a loss recorded today expires tomorrow, which is two
    // days of chances, and that is what the 48-hour promise means.
    test('a loss recorded today leaves two days', () {
      final state = RestoreState.fromJson(status(
        lostAt: dayOffset(0),
        expiresOn: dayOffset(1),
      ));

      expect(state.daysLeft, 2);
    });

    test('a loss recorded yesterday leaves today only', () {
      final state = RestoreState.fromJson(status(
        lostAt: dayOffset(-1),
        expiresOn: dayOffset(0),
      ));

      expect(state.daysLeft, 1);
    });

    test('an expired offer has no days left, never a negative count', () {
      final state = RestoreState.fromJson(status(
        canRestore: false,
        reason: 'restore_window_passed',
        expiresOn: dayOffset(-2),
      ));

      expect(state.daysLeft, lessThanOrEqualTo(0));
    });
  });

  group('RestoreResult.fromJson', () {
    test('folds the rebuilt days into the restored number', () {
      final result = RestoreResult.fromJson(const {
        'ok': true,
        'restored_streak': 25,
        'lost_streak': 23,
        'kept_streak': 2,
        'remaining': 1,
        'needs_study_today': false,
      });

      expect(result.restoredStreak, 25);
      expect(result.lostStreak, 23);
      expect(result.keptStreak, 2);
      expect(result.needsStudyToday, isFalse);
    });

    // The restored chain is continuous but not safe: skip today and it breaks
    // again tonight. The sheet's call to action depends on this flag.
    test('flags a restored streak that still needs today', () {
      final result = RestoreResult.fromJson(const {
        'ok': true,
        'restored_streak': 23,
        'lost_streak': 23,
        'kept_streak': 0,
        'remaining': 0,
        'needs_study_today': true,
      });

      expect(result.needsStudyToday, isTrue);
      expect(result.keptStreak, 0);
    });

    test('falls back to the restored number when lost_streak is absent', () {
      final result = RestoreResult.fromJson(const {'restored_streak': 9});

      expect(result.lostStreak, 9);
      expect(result.remaining, 0);
      expect(result.needsStudyToday, isFalse);
    });
  });

  group('StreakNotRestorableException', () {
    test('names the real reason for each server refusal', () {
      expect(
        const StreakNotRestorableException('restore_window_passed').toString(),
        contains('48 hours'),
      );
      expect(
        const StreakNotRestorableException('no_restores_left').toString(),
        contains('resets'),
      );
      expect(
        const StreakNotRestorableException('restore_locked').toString(),
        contains('Upgrade'),
      );
    });

    test('an unknown reason still says something useful', () {
      final message =
          const StreakNotRestorableException('something_new').toString();

      expect(message, isNotEmpty);
      expect(message, isNot(contains('something_new')));
    });
  });
}
