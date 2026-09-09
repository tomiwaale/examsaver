// Referral models — mirror migration 091.

/// Where a referral has got to. The ids are the `status` check-constraint
/// values in migration 091 — keep them in step.
enum ReferralStatus {
  /// Attributed at signup; the friend hasn't done real work yet.
  pending('pending', 'Joined — not started yet'),

  /// The friend uploaded, but the referrer was over their monthly cap.
  qualified('qualified', 'Ready — pays out next month'),

  /// Days granted.
  rewarded('rewarded', 'Earned'),

  /// Reversed by an admin.
  voided('void', 'Not counted');

  const ReferralStatus(this.id, this.label);

  final String id;
  final String label;

  static ReferralStatus fromId(String? id) => switch (id) {
        'qualified' => ReferralStatus.qualified,
        'rewarded' => ReferralStatus.rewarded,
        'void' => ReferralStatus.voided,
        _ => ReferralStatus.pending,
      };
}

/// One invited friend, as the referrer sees them.
class ReferralModel {
  final String id;
  final ReferralStatus status;
  final int? rewardDays;
  final DateTime createdAt;
  final DateTime? rewardedAt;

  const ReferralModel({
    required this.id,
    required this.status,
    required this.createdAt,
    this.rewardDays,
    this.rewardedAt,
  });

  factory ReferralModel.fromJson(Map<String, dynamic> j) => ReferralModel(
        id: j['id'] as String,
        status: ReferralStatus.fromId(j['status'] as String?),
        rewardDays: j['reward_days'] as int?,
        createdAt:
            DateTime.tryParse(j['created_at'] as String? ?? '')?.toLocal() ??
                DateTime.now(),
        rewardedAt: j['rewarded_at'] == null
            ? null
            : DateTime.tryParse(j['rewarded_at'] as String)?.toLocal(),
      );
}

/// The headline numbers for the referrals screen, from my_referral_summary().
class ReferralSummary {
  final String code;
  final DateTime? bonusProUntil;
  final int pendingCount;
  final int qualifiedCount;
  final int rewardedCount;
  final int daysEarned;

  /// Rewarded referrals still available this calendar month before the cap.
  final int monthlyRemaining;

  const ReferralSummary({
    required this.code,
    required this.pendingCount,
    required this.qualifiedCount,
    required this.rewardedCount,
    required this.daysEarned,
    required this.monthlyRemaining,
    this.bonusProUntil,
  });

  factory ReferralSummary.fromJson(Map<String, dynamic> j) => ReferralSummary(
        code: j['referral_code'] as String? ?? '',
        bonusProUntil: j['bonus_pro_until'] == null
            ? null
            : DateTime.tryParse(j['bonus_pro_until'] as String)?.toLocal(),
        pendingCount: (j['pending_count'] as num?)?.toInt() ?? 0,
        qualifiedCount: (j['qualified_count'] as num?)?.toInt() ?? 0,
        rewardedCount: (j['rewarded_count'] as num?)?.toInt() ?? 0,
        daysEarned: (j['days_earned'] as num?)?.toInt() ?? 0,
        monthlyRemaining: (j['monthly_remaining'] as num?)?.toInt() ?? 0,
      );

  bool get hasBonusLeft =>
      bonusProUntil != null && bonusProUntil!.isAfter(DateTime.now());

  /// The link a friend opens. Handled by the marketing site when the app
  /// isn't installed, and by the /join/:code deep link when it is.
  String get shareUrl => 'https://examsaverapp.com/join/$code';

  String get shareMessage =>
      "I've been using ExamSaver to turn my notes into quizzes and flashcards. "
      'Use my code $code when you sign up: $shareUrl';
}
