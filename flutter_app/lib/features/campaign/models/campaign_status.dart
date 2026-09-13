/// What `my_campaign_status()` (migration 102) tells a user about the weekly
/// prize campaign.
///
/// Note what is absent: there is no verified-activity count anywhere in this
/// model. Migration 092 §4 is explicit that `active_days_7d` is advisory and
/// must never gate anyone, because the promise made to users is "a 7-day
/// streak". A tracker that showed a verified-day number would tell a user they
/// are not qualifying when the rules say they are. The RPC does not send it,
/// and this model has nowhere to put it if it ever did.
library;

import '../../../core/utils/local_date.dart';

// ── Defensive readers ────────────────────────────────────────────────────────
//
// `as int?` only tolerates null; it still throws on a wrong type. And a
// Postgres NUMERIC arrives over PostgREST as a string often enough that
// coercing is the correct default rather than a paranoid one. Every reader
// below returns null instead of throwing, because the one thing this model may
// not do is raise on the home screen.

int? _int(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

num? _num(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}

String? _str(Map<String, dynamic> m, String key) {
  final v = m[key];
  return v is String ? v : null;
}

/// Why this user is not in the current week's draw.
enum CampaignBlock {
  /// Banned accounts never enter a cash draw.
  banned,

  /// Won recently and is sitting out.
  cooldown,

  /// Studying enough, but not on a charged plan. The conversion case.
  plan,

  /// On a qualifying plan, streak not there yet.
  streak,
}

CampaignBlock? _blockFrom(String? raw) => switch (raw) {
      'banned' => CampaignBlock.banned,
      'cooldown' => CampaignBlock.cooldown,
      'plan' => CampaignBlock.plan,
      'streak' => CampaignBlock.streak,
      _ => null,
    };

/// The prize structure for a week. Read from the server rather than hardcoded
/// so the amounts shown in the app are the amounts the ledger will pay.
class CampaignPrizes {
  final String currency;
  final num topAmount;
  final num drawAmount;
  final int drawCount;
  final int drawPoolSize;

  const CampaignPrizes({
    this.currency = 'NGN',
    this.topAmount = 0,
    this.drawAmount = 0,
    this.drawCount = 0,
    this.drawPoolSize = 0,
  });

  /// Total on offer in a week, which is the number the marketing leads with.
  num get totalPool => topAmount + (drawAmount * drawCount);

  String get symbol => currency == 'NGN' ? '₦' : '\$';

  String money(num amount) {
    final whole = amount.round();
    final digits = whole.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    return '$symbol$buffer';
  }

  factory CampaignPrizes.fromJson(Map<String, dynamic> j) => CampaignPrizes(
        currency: _str(j, 'currency') ?? 'NGN',
        topAmount: _num(j, 'top_amount') ?? 0,
        drawAmount: _num(j, 'draw_amount') ?? 0,
        drawCount: _int(j, 'draw_count') ?? 0,
        drawPoolSize: _int(j, 'draw_pool_size') ?? 0,
      );
}

class CampaignStatus {
  /// False outside the campaign window, and whenever we could not get a real
  /// answer. The home screen renders nothing at all in that case.
  final bool active;

  final int? weekNumber;
  final int weeksTotal;
  final DateTime? weekEndsOn;
  final DateTime? endsOn;
  final int daysLeftInWeek;
  final int minStreak;

  final int streak;
  final bool streakAlive;
  final bool studiedToday;

  /// Days of study still needed. Counts the whole bar when the streak is dead,
  /// because a dead streak restarts at zero.
  final int daysToQualify;

  final String planSource;
  final bool planQualifies;

  final bool eligible;
  final CampaignBlock? blockedReason;

  final bool cooldownActive;
  final DateTime? cooldownUntil;
  final int? lastWonWeek;
  final num? lastWonAmount;

  final CampaignPrizes prizes;

  /// Published before the draw runs, so the seed cannot be swapped once the
  /// pool is visible. Shown on the campaign screen as the fairness receipt.
  final String? seedHash;

  const CampaignStatus({
    required this.active,
    this.weekNumber,
    this.weeksTotal = 0,
    this.weekEndsOn,
    this.endsOn,
    this.daysLeftInWeek = 0,
    this.minStreak = 7,
    this.streak = 0,
    this.streakAlive = false,
    this.studiedToday = false,
    this.daysToQualify = 7,
    this.planSource = 'none',
    this.planQualifies = false,
    this.eligible = false,
    this.blockedReason,
    this.cooldownActive = false,
    this.cooldownUntil,
    this.lastWonWeek,
    this.lastWonAmount,
    this.prizes = const CampaignPrizes(),
    this.seedHash,
  });

  /// Nothing on offer. Returned for a signed-out user, outside the campaign,
  /// and on any error — see [CampaignStatus.fromJson].
  static const empty = CampaignStatus(active: false);

  /// True when this user is in the current week's draw.
  bool get isIn => active && eligible;

  /// True when the only thing missing is a subscription. The one state on this
  /// screen worth a paywall link.
  bool get needsPlanOnly => active && blockedReason == CampaignBlock.plan;

  /// Parses `my_campaign_status()`. Every field is read defensively.
  ///
  /// The RPC raises X0001 for a signed-out caller, and an app build can reach a
  /// database that has not run migration 102 at all — which surfaces as an
  /// undefined-function error, not as an empty row. Both have to land as "no
  /// campaign", because the alternative is an exception on the home screen,
  /// which is the app's front door.
  factory CampaignStatus.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> sub(String key) =>
        (j[key] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};

    DateTime? day(Map<String, dynamic> from, String key) {
      final raw = from[key];
      if (raw is! String) return null;
      final parsed = DateTime.tryParse(raw);
      return parsed == null ? null : dateOnly(parsed);
    }

    final campaign = sub('campaign');
    final streak = sub('streak');
    final plan = sub('plan');
    final entry = sub('entry');
    final cooldown = sub('cooldown');
    final draw = sub('draw');

    return CampaignStatus(
      active: campaign['active'] == true,
      weekNumber: _int(campaign, 'week_number'),
      weeksTotal: _int(campaign, 'weeks_total') ?? 0,
      weekEndsOn: day(campaign, 'week_ends_on'),
      endsOn: day(campaign, 'ends_on'),
      daysLeftInWeek: _int(campaign, 'days_left_in_week') ?? 0,
      minStreak: _int(campaign, 'min_streak') ?? 7,
      streak: _int(streak, 'current') ?? 0,
      streakAlive: streak['alive'] == true,
      studiedToday: streak['studied_today'] == true,
      daysToQualify: _int(streak, 'days_to_qualify') ?? 7,
      planSource: _str(plan, 'plan_source') ?? 'none',
      planQualifies: plan['qualifies'] == true,
      eligible: entry['eligible'] == true,
      blockedReason: _blockFrom(_str(entry, 'blocked_reason')),
      cooldownActive: cooldown['active'] == true,
      cooldownUntil: day(cooldown, 'until_date'),
      lastWonWeek: _int(cooldown, 'last_won_week'),
      lastWonAmount: _num(cooldown, 'last_won_amount'),
      prizes: CampaignPrizes.fromJson(sub('prizes')),
      seedHash: _str(draw, 'seed_hash'),
    );
  }
}
