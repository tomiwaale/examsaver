import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/features/campaign/models/campaign_status.dart';
import 'package:examsaver/features/billing/services/iap_service.dart';

/// The campaign card renders above the fold on the home screen, so
/// CampaignStatus.fromJson is on the app's front door. It has to survive a
/// database that has not run migration 102, a signed-out race, and any partial
/// payload — by reporting "no campaign", never by throwing.
void main() {
  group('CampaignStatus.fromJson survives anything', () {
    test('an empty object is simply not active', () {
      final s = CampaignStatus.fromJson(const {});
      expect(s.active, isFalse);
      expect(s.eligible, isFalse);
      expect(s.streak, 0);
      expect(s.minStreak, 7);
      expect(s.blockedReason, isNull);
    });

    test('nulls in every slot do not throw', () {
      final s = CampaignStatus.fromJson(const {
        'campaign': null,
        'streak': null,
        'plan': null,
        'entry': null,
        'cooldown': null,
        'prizes': null,
        'draw': null,
      });
      expect(s.active, isFalse);
      expect(s.prizes.currency, 'NGN');
      expect(s.seedHash, isNull);
    });

    test('wrong-typed values fall back instead of crashing', () {
      final s = CampaignStatus.fromJson(const {
        'campaign': {'active': 'yes', 'week_number': 'three', 'min_streak': null},
        'streak': {'current': {'nope': 1}, 'alive': 1},
        'entry': {'eligible': 'true', 'blocked_reason': 42},
      });
      // 'yes' is not true, 'three' is not a number, a map is not an int:
      // each degrades to the safe default rather than throwing a cast error
      // on the home screen.
      expect(s.active, isFalse);
      expect(s.weekNumber, isNull);
      expect(s.minStreak, 7);
      expect(s.streak, 0);
      expect(s.streakAlive, isFalse);
      expect(s.eligible, isFalse);
      expect(s.blockedReason, isNull);
    });

    test('numeric strings are coerced, not discarded', () {
      // PostgREST hands back NUMERIC columns as strings often enough that
      // dropping them would silently zero out real prize amounts.
      final s = CampaignStatus.fromJson(const {
        'campaign': {'active': true, 'week_number': '3'},
        'streak': {'current': '9', 'days_to_qualify': '0'},
        'prizes': {'top_amount': '6000', 'draw_amount': '2000.00'},
        'cooldown': {'last_won_amount': '2000'},
      });
      expect(s.weekNumber, 3);
      expect(s.streak, 9);
      expect(s.daysToQualify, 0);
      expect(s.prizes.topAmount, 6000);
      expect(s.prizes.drawAmount, 2000);
      expect(s.lastWonAmount, 2000);
    });

    test('an unparseable date becomes null, not an exception', () {
      final s = CampaignStatus.fromJson(const {
        'campaign': {'active': true, 'ends_on': 'not-a-date', 'week_ends_on': 17},
        'cooldown': {'until_date': ''},
      });
      expect(s.endsOn, isNull);
      expect(s.weekEndsOn, isNull);
      expect(s.cooldownUntil, isNull);
    });

    test('a full payload parses', () {
      final s = CampaignStatus.fromJson(const {
        'campaign': {
          'active': true,
          'week_number': 3,
          'weeks_total': 11,
          'week_ends_on': '2026-09-27',
          'ends_on': '2026-11-29',
          'days_left_in_week': 4,
          'min_streak': 7,
        },
        'streak': {
          'current': 5,
          'alive': true,
          'studied_today': true,
          'days_to_qualify': 2,
        },
        'plan': {'plan_source': 'paid', 'qualifies': true},
        'entry': {'eligible': false, 'blocked_reason': 'streak'},
        'cooldown': {'active': false},
        'prizes': {
          'currency': 'NGN',
          'top_amount': 6000,
          'draw_amount': 2000,
          'draw_count': 2,
          'draw_pool_size': 20,
        },
        'draw': {'seed_hash': 'abc123'},
      });

      expect(s.active, isTrue);
      expect(s.weekNumber, 3);
      expect(s.weeksTotal, 11);
      expect(s.daysToQualify, 2);
      expect(s.blockedReason, CampaignBlock.streak);
      expect(s.prizes.totalPool, 10000);
      expect(s.seedHash, 'abc123');
      expect(s.endsOn, DateTime(2026, 11, 29));
    });
  });

  group('the message a user is shown', () {
    CampaignStatus build({required String? blocked, int streak = 0}) =>
        CampaignStatus.fromJson({
          'campaign': const {'active': true, 'week_number': 3, 'min_streak': 7},
          'streak': {'current': streak, 'alive': true, 'days_to_qualify': 0},
          'entry': {'eligible': blocked == null, 'blocked_reason': blocked},
        });

    test('a free user already studying enough is told it is the plan', () {
      // Precedence is decided server-side (plan before streak) so that the
      // honest answer for this user is "you just need a plan", not "study
      // more" — they are already studying enough.
      final s = build(blocked: 'plan', streak: 9);
      expect(s.blockedReason, CampaignBlock.plan);
      expect(s.needsPlanOnly, isTrue);
      expect(s.isIn, isFalse);
    });

    test('a qualifying subscriber is in', () {
      final s = build(blocked: null, streak: 9);
      expect(s.isIn, isTrue);
      expect(s.needsPlanOnly, isFalse);
    });

    test('cooldown is distinct from every other block', () {
      expect(build(blocked: 'cooldown').blockedReason, CampaignBlock.cooldown);
      expect(build(blocked: 'banned').blockedReason, CampaignBlock.banned);
      expect(build(blocked: 'nonsense').blockedReason, isNull);
    });

    test('empty is inert', () {
      expect(CampaignStatus.empty.active, isFalse);
      expect(CampaignStatus.empty.isIn, isFalse);
      expect(CampaignStatus.empty.needsPlanOnly, isFalse);
    });
  });

  group('money formatting', () {
    const prizes = CampaignPrizes(
      currency: 'NGN',
      topAmount: 6000,
      drawAmount: 2000,
      drawCount: 2,
    );

    test('groups thousands', () {
      expect(prizes.money(10000), '₦10,000');
      expect(prizes.money(6000), '₦6,000');
      expect(prizes.money(950), '₦950');
      expect(prizes.money(1200000), '₦1,200,000');
    });

    test('total pool is the headline figure', () {
      expect(prizes.totalPool, 10000);
    });

    test('non-naira uses a dollar sign', () {
      expect(const CampaignPrizes(currency: 'USD').money(5), r'$5');
    });
  });

  group('IAP product ids', () {
    test('weekly products are listed for both plans', () {
      expect(kIapProductIds, contains('examsaver_standard_weekly'));
      expect(kIapProductIds, contains('examsaver_premium_weekly'));
      expect(kIapWeeklyProductIds.every(kIapProductIds.contains), isTrue);
    });

    test('every id follows examsaver_{plan}_{cycle}', () {
      final pattern =
          RegExp(r'^examsaver_(standard|premium)_(weekly|monthly|yearly)$');
      for (final id in kIapProductIds) {
        expect(pattern.hasMatch(id), isTrue, reason: '$id is malformed');
      }
    });

    test('all six combinations exist', () {
      expect(kIapProductIds.length, 6);
    });
  });
}
