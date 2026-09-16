// Subscription plan state — mirrors the /billing/status API response.

class PlanLimits {
  final int uploadsPerMonth;
  final int maxFileSizeMb;
  final int mcqPerDoc;
  final int flashcardPerDoc;
  final int fillBlankPerDoc;
  final int chatMessagesPerDay; // -1 = unlimited
  final bool canSetDifficulty;
  final bool canUsmleMode;
  final bool canYoutubeImport;
  final bool canExport;
  final bool canSendSharedSets;
  final int streakFreezesPerMonth; // -1 = unlimited
  final int streakRestoresPerMonth; // -1 = unlimited
  final bool hasAnalytics;
  final bool hasOfflineMode;
  final bool hasExamSimulation;

  /// Recording minutes per month. -1 = unlimited.
  final int noteMinutesPerMonth;

  /// Clinical case sessions a month. -1 = unlimited.
  final int clinicalCasesPerMonth;

  const PlanLimits({
    required this.uploadsPerMonth,
    required this.maxFileSizeMb,
    required this.mcqPerDoc,
    required this.flashcardPerDoc,
    required this.fillBlankPerDoc,
    required this.chatMessagesPerDay,
    required this.canSetDifficulty,
    required this.canUsmleMode,
    required this.canYoutubeImport,
    required this.canExport,
    required this.canSendSharedSets,
    required this.streakFreezesPerMonth,
    required this.streakRestoresPerMonth,
    required this.hasAnalytics,
    required this.hasOfflineMode,
    required this.hasExamSimulation,
    this.noteMinutesPerMonth = 30,
    this.clinicalCasesPerMonth = 1,
  });

  factory PlanLimits.fromJson(Map<String, dynamic> j) => PlanLimits(
        uploadsPerMonth: j['uploads_per_month'] as int,
        maxFileSizeMb: j['max_file_size_mb'] as int,
        mcqPerDoc: j['mcq_per_doc'] as int,
        flashcardPerDoc: j['flashcard_per_doc'] as int,
        fillBlankPerDoc: j['fill_blank_per_doc'] as int,
        chatMessagesPerDay: j['chat_messages_per_day'] as int,
        canSetDifficulty: j['can_set_difficulty'] as bool,
        canUsmleMode: j['can_usmle_mode'] as bool,
        // Nullable: a backend deployed before migration 084 omits this key.
        canYoutubeImport: j['can_youtube_import'] as bool? ?? false,
        canExport: j['can_export'] as bool,
        canSendSharedSets: j['can_send_shared_sets'] as bool,
        streakFreezesPerMonth: j['streak_freezes_per_month'] as int,
        // Nullable: a backend deployed before migration 101 omits this key.
        streakRestoresPerMonth: j['streak_restores_per_month'] as int? ?? 0,
        hasAnalytics: j['has_analytics'] as bool,
        hasOfflineMode: j['has_offline_mode'] as bool,
        hasExamSimulation: j['has_exam_simulation'] as bool,
        // Nullable: a backend deployed before migration 105 omits this key.
        noteMinutesPerMonth: j['note_minutes_per_month'] as int? ?? 30,
        // Nullable-tolerant like every field here: the backend can deploy
        // ahead of its migration, and a hard cast would crash the app on a
        // payload that is merely older than this build.
        clinicalCasesPerMonth: j['clinical_cases_per_month'] as int? ?? 1,
      );

  static const free = PlanLimits(
    uploadsPerMonth: 3,
    maxFileSizeMb: 5,
    mcqPerDoc: 15,
    flashcardPerDoc: 10,
    fillBlankPerDoc: 10,
    chatMessagesPerDay: 3,
    canSetDifficulty: false,
    canUsmleMode: false,
    canYoutubeImport: false,
    canExport: false,
    canSendSharedSets: false,
    streakFreezesPerMonth: 0,
    streakRestoresPerMonth: 0,
    hasAnalytics: false,
    hasOfflineMode: false,
    hasExamSimulation: false,
    noteMinutesPerMonth: 30,
    clinicalCasesPerMonth: 1,
  );
}

class UsageStats {
  final int uploadsUsed;
  final int chatMessagesUsed;

  /// Seconds, not minutes: a 40-second note shouldn't cost a whole one, and
  /// the server reconciles against the provider's own measurement.
  final int noteSecondsUsed;

  /// Whole sessions, charged once at start — never part-used.
  final int clinicalCasesUsed;

  const UsageStats({
    this.uploadsUsed = 0,
    this.chatMessagesUsed = 0,
    this.noteSecondsUsed = 0,
    this.clinicalCasesUsed = 0,
  });

  factory UsageStats.fromJson(Map<String, dynamic> j) => UsageStats(
        uploadsUsed: j['uploads_used'] as int? ?? 0,
        chatMessagesUsed: j['chat_messages_used'] as int? ?? 0,
        noteSecondsUsed: j['note_seconds_used'] as int? ?? 0,
        clinicalCasesUsed: j['clinical_cases_used'] as int? ?? 0,
      );
}

/// Prices for one plan, straight from the subscription_plans table (admin-editable).
class PlanPricing {
  final double weeklyNgn;
  final double weeklyUsd;
  final double monthlyNgn;
  final double monthlyUsd;
  final double yearlyNgn;
  final double yearlyUsd;

  const PlanPricing({
    required this.weeklyNgn,
    required this.weeklyUsd,
    required this.monthlyNgn,
    required this.monthlyUsd,
    required this.yearlyNgn,
    required this.yearlyUsd,
  });

  /// Price for one billing cycle in one currency, or 0 when it isn't
  /// configured — callers fall back to their built-in defaults on 0.
  double forCycle(String cycle, {required bool isNgn}) {
    switch (cycle) {
      case 'weekly':
        return isNgn ? weeklyNgn : weeklyUsd;
      case 'yearly':
        return isNgn ? yearlyNgn : yearlyUsd;
      default:
        return isNgn ? monthlyNgn : monthlyUsd;
    }
  }

  factory PlanPricing.fromJson(Map<String, dynamic> j) => PlanPricing(
        weeklyNgn: (j['weekly_price_ngn'] as num?)?.toDouble() ?? 0,
        weeklyUsd: (j['weekly_price_usd'] as num?)?.toDouble() ?? 0,
        monthlyNgn: (j['monthly_price_ngn'] as num?)?.toDouble() ?? 0,
        monthlyUsd: (j['monthly_price_usd'] as num?)?.toDouble() ?? 0,
        yearlyNgn: (j['yearly_price_ngn'] as num?)?.toDouble() ?? 0,
        yearlyUsd: (j['yearly_price_usd'] as num?)?.toDouble() ?? 0,
      );
}

enum PlanTier { free, standard, premium }

enum PlanStatus { active, trialing, pastDue, cancelled, expired }

class SubscriptionState {
  final PlanTier plan;
  final PlanStatus planStatus;
  final String billingCurrency;
  final String countryCode;
  // Which channel owns the live subscription: 'flutterwave' | 'google_play' | null.
  final String? billingProvider;
  final DateTime? currentPeriodEnd;
  final DateTime? trialEndsAt;
  // When referral bonus days run out (migration 091), or null if none were
  // ever earned. Separate from currentPeriodEnd: the renewal webhook rewrites
  // that column on every charge and would wipe the bonus.
  final DateTime? bonusProUntil;
  // Why the user is on [plan]: 'paid' | 'referral_bonus' | 'none'.
  final String planSource;
  final PlanLimits limits;
  final UsageStats usage;
  final bool isLoading;
  final String? error;

  const SubscriptionState({
    this.plan = PlanTier.free,
    this.planStatus = PlanStatus.active,
    this.billingCurrency = 'NGN',
    this.countryCode = 'NG',
    this.billingProvider,
    this.currentPeriodEnd,
    this.trialEndsAt,
    this.bonusProUntil,
    this.planSource = 'none',
    this.limits = PlanLimits.free,
    this.usage = const UsageStats(),
    this.isLoading = false,
    this.error,
  });

  bool get isPaid => plan != PlanTier.free;
  bool get isPremium => plan == PlanTier.premium;
  bool get isStandard => plan == PlanTier.standard;

  /// True when the user's access comes from referral days rather than money.
  /// The paywall shows these users what they have instead of an upgrade CTA —
  /// there is nothing for them to buy right now.
  bool get isOnReferralBonus => planSource == 'referral_bonus';

  bool get isGooglePlayManaged => billingProvider == 'google_play';
  bool get isFlutterwaveManaged => billingProvider == 'flutterwave';

  /// How many uploads are left this month. Returns null if unlimited.
  int? get uploadsRemaining {
    if (limits.uploadsPerMonth == -1) return null;
    final remaining = limits.uploadsPerMonth - usage.uploadsUsed;
    return remaining < 0 ? 0 : remaining;
  }

  /// Recording minutes left this month, or null when uncapped.
  ///
  /// Rounded down, so a student with 90 seconds left is told they have 1
  /// minute rather than 2 and then refused.
  int? get noteMinutesRemaining {
    if (limits.noteMinutesPerMonth == -1) return null;
    final remaining =
        limits.noteMinutesPerMonth - (usage.noteSecondsUsed ~/ 60);
    return remaining < 0 ? 0 : remaining;
  }

  String get planDisplayName {
    switch (plan) {
      case PlanTier.free:
        return 'Free';
      case PlanTier.standard:
        return 'Standard';
      case PlanTier.premium:
        return 'Premium';
    }
  }

  SubscriptionState copyWith({
    PlanTier? plan,
    PlanStatus? planStatus,
    String? billingCurrency,
    String? countryCode,
    String? billingProvider,
    DateTime? currentPeriodEnd,
    DateTime? trialEndsAt,
    DateTime? bonusProUntil,
    String? planSource,
    PlanLimits? limits,
    UsageStats? usage,
    bool? isLoading,
    String? error,
  }) =>
      SubscriptionState(
        plan: plan ?? this.plan,
        planStatus: planStatus ?? this.planStatus,
        billingCurrency: billingCurrency ?? this.billingCurrency,
        countryCode: countryCode ?? this.countryCode,
        billingProvider: billingProvider ?? this.billingProvider,
        currentPeriodEnd: currentPeriodEnd ?? this.currentPeriodEnd,
        trialEndsAt: trialEndsAt ?? this.trialEndsAt,
        bonusProUntil: bonusProUntil ?? this.bonusProUntil,
        planSource: planSource ?? this.planSource,
        limits: limits ?? this.limits,
        usage: usage ?? this.usage,
        isLoading: isLoading ?? this.isLoading,
        error: error,
      );
}
