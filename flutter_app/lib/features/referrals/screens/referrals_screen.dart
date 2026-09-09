import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/referral_models.dart';
import '../providers/referral_provider.dart';

/// Invite friends, earn premium days.
///
/// The reward only lands once an invited friend actually uploads something —
/// stated plainly up front, because a user who expects to be paid at signup
/// and isn't will read it as the feature being broken.
class ReferralsScreen extends ConsumerWidget {
  const ReferralsScreen({super.key});

  static const _rewardDays = 7;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(referralSummaryProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Invite friends'),
        backgroundColor: AppColors.background,
        elevation: 0,
      ),
      body: summary.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => _ErrorState(
          onRetry: () => ref.invalidate(referralSummaryProvider),
        ),
        data: (data) => data.code.isEmpty
            ? _ErrorState(onRetry: () => ref.invalidate(referralSummaryProvider))
            : RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(referralSummaryProvider);
                  ref.invalidate(myReferralsProvider);
                },
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  children: [
                    const Text(
                      'Give your notes a study buddy',
                      style: AppTextStyles.displayMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Share your code. When a friend signs up and adds their '
                      'first material, you get $_rewardDays days of Premium — '
                      'free.',
                      style: AppTextStyles.bodyMedium
                          .copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 24),
                    _CodeCard(summary: data),
                    const SizedBox(height: 20),
                    _StatsRow(summary: data),
                    if (data.hasBonusLeft) ...[
                      const SizedBox(height: 16),
                      _BonusBanner(until: data.bonusProUntil!),
                    ],
                    if (data.monthlyRemaining == 0) ...[
                      const SizedBox(height: 16),
                      const _CapNotice(),
                    ],
                    const SizedBox(height: 28),
                    const _HowItWorks(rewardDays: _rewardDays),
                    const SizedBox(height: 28),
                    const _ReferralList(),
                  ],
                ),
              ),
      ),
    );
  }
}

class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.summary});

  final ReferralSummary summary;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Text(
            'YOUR CODE',
            style: AppTextStyles.labelSmall.copyWith(
              color: Colors.white70,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 10),
          // Tap-to-copy as well as the button below: on a shared screenshot the
          // code is the thing people reach for first.
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _copy(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                summary.code,
                style: AppTextStyles.displayLarge.copyWith(
                  color: Colors.white,
                  letterSpacing: 6,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _copy(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () {
                    HapticService.selection();
                    SharePlus.instance.share(
                      ShareParams(
                        text: summary.shareMessage,
                        subject: 'Join me on ExamSaver',
                      ),
                    );
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text('Share'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _copy(BuildContext context) {
    HapticService.selection();
    Clipboard.setData(ClipboardData(text: summary.shareMessage));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Invite copied to your clipboard')),
      );
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.summary});

  final ReferralSummary summary;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _StatTile(
          value: '${summary.rewardedCount}',
          label: summary.rewardedCount == 1 ? 'friend joined' : 'friends joined',
        ),
        const SizedBox(width: 12),
        _StatTile(
          value: '${summary.daysEarned}',
          label: 'days earned',
          highlight: true,
        ),
        const SizedBox(width: 12),
        _StatTile(
          value: '${summary.pendingCount}',
          label: 'still to start',
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.value,
    required this.label,
    this.highlight = false,
  });

  final String value;
  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: highlight ? AppColors.accent : AppColors.border,
            width: highlight ? 1.5 : 1,
          ),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: AppTextStyles.headingMedium.copyWith(
                color: highlight ? AppColors.primary : AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              style: AppTextStyles.labelSmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _BonusBanner extends StatelessWidget {
  const _BonusBanner({required this.until});

  final DateTime until;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.success.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.workspace_premium_rounded,
              color: AppColors.success, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Premium unlocked until '
              '${DateFormat('d MMM y').format(until)}',
              style: AppTextStyles.bodyMedium
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _CapNotice extends StatelessWidget {
  const _CapNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.hourglass_bottom_rounded,
              color: AppColors.warning, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              "You've hit this month's reward limit. Keep inviting — friends "
              'who join now pay out next month.',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({required this.rewardDays});

  final int rewardDays;

  @override
  Widget build(BuildContext context) {
    const steps = [
      (
        Icons.ios_share_rounded,
        'Share your code',
        'Send it to a friend who studies.',
      ),
      (
        Icons.person_add_alt_1_rounded,
        'They sign up with it',
        'They enter the code when creating their account.',
      ),
      (
        Icons.auto_awesome_rounded,
        'They add a material',
        'The reward unlocks once they upload something real.',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('How it works', style: AppTextStyles.headingSmall),
        const SizedBox(height: 12),
        for (final (icon, title, body) in steps) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: AppTextStyles.bodyMedium
                            .copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      body,
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        Text(
          'You earn $rewardDays days of Premium per friend, for up to 10 '
          'friends a month.',
          style:
              AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

class _ReferralList extends ConsumerWidget {
  const _ReferralList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final referrals = ref.watch(myReferralsProvider);

    return referrals.when(
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
      data: (items) {
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your invites', style: AppTextStyles.headingSmall),
            const SizedBox(height: 12),
            for (final r in items) ...[
              _ReferralTile(referral: r),
              const SizedBox(height: 8),
            ],
          ],
        );
      },
    );
  }
}

class _ReferralTile extends StatelessWidget {
  const _ReferralTile({required this.referral});

  final ReferralModel referral;

  @override
  Widget build(BuildContext context) {
    final rewarded = referral.status == ReferralStatus.rewarded;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(
            rewarded
                ? Icons.check_circle_rounded
                : Icons.schedule_rounded,
            size: 20,
            color: rewarded ? AppColors.success : AppColors.textMuted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Deliberately no name or email: the referee never agreed to
                // be listed in someone else's dashboard.
                Text(
                  'Joined ${DateFormat('d MMM').format(referral.createdAt)}',
                  style: AppTextStyles.bodyMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  referral.status.label,
                  style: AppTextStyles.labelSmall
                      .copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          if (rewarded && referral.rewardDays != null)
            Text(
              '+${referral.rewardDays}d',
              style: AppTextStyles.bodyMedium.copyWith(
                color: AppColors.success,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded,
                size: 40, color: AppColors.textMuted),
            const SizedBox(height: 12),
            Text(
              "We couldn't load your invite code.",
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
