/// The weekly prize campaign, in full.
///
/// The home-screen card answers "am I in?". This screen has to answer the
/// questions that make a cash promise credible: what the prizes are, how the
/// draw is decided, and why the random half is not rigged. That last part is
/// the seed commitment — published before the draw runs, verifiable after.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../billing/screens/paywall_screen.dart';
import '../models/campaign_status.dart';
import '../providers/campaign_provider.dart';

class CampaignScreen extends ConsumerWidget {
  const CampaignScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(campaignStatusProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Weekly draw'),
        backgroundColor: AppColors.background,
        elevation: 0,
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        // No retry button: there is no user action that fixes this, and the
        // provider already falls back to cache before it ever errors.
        error: (_, __) => const _Inactive(),
        data: (status) => !status.active
            ? const _Inactive()
            : RefreshIndicator(
                onRefresh: () async => ref.invalidate(campaignStatusProvider),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  children: [
                    _Header(status: status),
                    const SizedBox(height: 20),
                    _StatusCard(status: status),
                    const SizedBox(height: 20),
                    _PrizeBreakdown(status: status),
                    const SizedBox(height: 24),
                    _HowItWorks(status: status),
                    if (status.seedHash != null) ...[
                      const SizedBox(height: 24),
                      _FairnessReceipt(seedHash: status.seedHash!),
                    ],
                    const SizedBox(height: 24),
                    _EndsNotice(status: status),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Inactive extends StatelessWidget {
  const _Inactive();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.emoji_events_outlined,
                size: 44, color: AppColors.textMuted),
            const SizedBox(height: 14),
            Text(
              'No draw running right now',
              style: AppTextStyles.headingSmall
                  .copyWith(color: AppColors.textPrimary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Keep your streak going — it is what every one of these is built on.',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final CampaignStatus status;
  const _Header({required this.status});

  @override
  Widget build(BuildContext context) {
    final p = status.prizes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${p.money(p.totalPool)} every week',
          style: AppTextStyles.displayMedium,
        ),
        const SizedBox(height: 8),
        Text(
          status.weekNumber == null
              ? 'Study ${status.minStreak} days in a row on a paid plan to enter.'
              : 'Week ${status.weekNumber} of ${status.weeksTotal}. '
                  'Study ${status.minStreak} days in a row on a paid plan to enter.',
          style: AppTextStyles.bodyMedium
              .copyWith(color: AppColors.textSecondary, height: 1.4),
        ),
      ],
    );
  }
}

/// Where this user stands, and the one thing they can do about it.
class _StatusCard extends ConsumerWidget {
  final CampaignStatus status;
  const _StatusCard({required this.status});

  /// Opens the paywall as a sheet, the way every other upgrade prompt in the
  /// app does, then re-reads campaign status so subscribing from here updates
  /// this card instead of leaving it saying "you need a plan".
  Future<void> _openPaywall(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        maxChildSize: 0.97,
        minChildSize: 0.6,
        builder: (_, __) => const ClipRRect(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          child: PaywallScreen(reason: UpgradeReason.generic),
        ),
      ),
    );
    await ref.read(subscriptionProvider.notifier).fetchStatus();
    ref.invalidate(campaignStatusProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocked = status.blockedReason;
    final accent = switch (blocked) {
      null => AppColors.success,
      CampaignBlock.streak => AppColors.streakFire,
      CampaignBlock.plan => AppColors.primary,
      CampaignBlock.cooldown => AppColors.gold,
      CampaignBlock.banned => AppColors.textMuted,
    };

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                blocked == null
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: accent,
              ),
              const SizedBox(width: 8),
              Text(
                blocked == null ? "You're in this week" : 'Not in yet',
                style: AppTextStyles.headingSmall.copyWith(color: accent),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // The streak bar. This is the promise, so this is what is shown —
          // 092 §4 is explicit that the verified-activity count is advisory and
          // must never appear as the gate.
          _StreakBar(status: status),
          const SizedBox(height: 14),

          Text(_explain(status),
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary, height: 1.45)),

          if (blocked == CampaignBlock.plan) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => _openPaywall(context, ref),
                style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
                child: const Text('See plans'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _explain(CampaignStatus s) {
    switch (s.blockedReason) {
      case null:
        return 'Your entry is locked in for this week. The top score takes '
            '${s.prizes.money(s.prizes.topAmount)}, and '
            '${s.prizes.drawCount} more winners are drawn from the top '
            '${s.prizes.drawPoolSize}.';
      case CampaignBlock.streak:
        final d = s.daysToQualify;
        if (!s.streakAlive) {
          return 'Your streak has lapsed, so the count starts again. '
              '$d days of study from today puts you in.';
        }
        return d == 1
            ? 'One more day of study and you are in this week\'s draw.'
            : '$d more days of study and you are in this week\'s draw.';
      case CampaignBlock.plan:
        return s.streakAlive && s.daysToQualify == 0
            ? 'Your ${s.streak}-day streak already clears the bar. The draw is '
                'for subscribers, so a plan is the only thing between you and '
                'an entry. Weekly plans start at ₦1,200.'
            : 'The draw is for subscribers on a charged plan. Trials, comped '
                'accounts and referral bonus days do not qualify.';
      case CampaignBlock.cooldown:
        final until = s.cooldownUntil;
        return 'You won recently, so you sit out two weeks — it keeps one '
            'person from taking every prize. '
            '${until == null ? '' : 'You can enter again from ${until.day}/${until.month}.'}';
      case CampaignBlock.banned:
        return 'This account is not eligible for the weekly prize draw.';
    }
  }
}

class _StreakBar extends StatelessWidget {
  final CampaignStatus status;
  const _StreakBar({required this.status});

  @override
  Widget build(BuildContext context) {
    final target = status.minStreak;
    final done = status.streakAlive ? status.streak.clamp(0, target) : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Study streak',
                style: AppTextStyles.caption
                    .copyWith(color: AppColors.textSecondary)),
            Text('$done of $target days',
                style: AppTextStyles.caption.copyWith(
                    color: AppColors.textPrimary, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: List.generate(target, (i) {
            final filled = i < done;
            return Expanded(
              child: Container(
                height: 6,
                margin: EdgeInsets.only(right: i == target - 1 ? 0 : 4),
                decoration: BoxDecoration(
                  color: filled
                      ? AppColors.streakFire
                      : AppColors.streakFire.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _PrizeBreakdown extends StatelessWidget {
  final CampaignStatus status;
  const _PrizeBreakdown({required this.status});

  @override
  Widget build(BuildContext context) {
    final p = status.prizes;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          _PrizeRow(
            icon: Icons.workspace_premium_rounded,
            color: AppColors.gold,
            title: 'Top score',
            amount: p.money(p.topAmount),
            detail: 'Highest score in the week\'s quiz',
          ),
          const Divider(height: 22, color: AppColors.divider),
          _PrizeRow(
            icon: Icons.casino_rounded,
            color: AppColors.primary,
            title: '${p.drawCount} random winners',
            amount: '${p.money(p.drawAmount)} each',
            detail: 'Drawn from the top ${p.drawPoolSize}',
          ),
        ],
      ),
    );
  }
}

class _PrizeRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String amount;
  final String detail;

  const _PrizeRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.amount,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: AppTextStyles.bodyMedium
                      .copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(detail,
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.textSecondary)),
            ],
          ),
        ),
        Text(amount,
            style: AppTextStyles.bodyMedium
                .copyWith(fontWeight: FontWeight.w700, color: color)),
      ],
    );
  }
}

class _HowItWorks extends StatelessWidget {
  final CampaignStatus status;
  const _HowItWorks({required this.status});

  @override
  Widget build(BuildContext context) {
    final steps = [
      'Study ${status.minStreak} days in a row. Your streak has to be live — '
          'studied today or yesterday.',
      'Be on a charged plan. Trials, comped accounts and referral bonus days '
          'do not qualify.',
      'Take the week\'s quiz. The highest score takes the top prize; everyone '
          'in the top ${status.prizes.drawPoolSize} is in the random draw.',
      'Winners sit out the next two weeks, so the same person cannot take '
          'every prize.',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('How it works', style: AppTextStyles.headingSmall),
        const SizedBox(height: 12),
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Text('${i + 1}',
                      style: AppTextStyles.caption.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(steps[i],
                      style: AppTextStyles.bodySmall.copyWith(
                          color: AppColors.textSecondary, height: 1.45)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The commitment to this week's random draw.
///
/// The seed is chosen and its hash published before the draw runs, so it
/// cannot be swapped once the pool is known. After the draw the seed itself is
/// published, and anyone can recompute md5("seed:user_id") for the pool, sort,
/// and check the winners match. This block is what makes that claim checkable
/// rather than merely stated.
class _FairnessReceipt extends StatelessWidget {
  final String seedHash;
  const _FairnessReceipt({required this.seedHash});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.verified_outlined,
                  size: 16, color: AppColors.textSecondary),
              const SizedBox(width: 6),
              Text('This week\'s draw seal',
                  style: AppTextStyles.labelMedium
                      .copyWith(color: AppColors.textPrimary)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'The random draw is locked to a secret number chosen before '
            'entries closed. Its fingerprint is below. When the draw runs we '
            'publish the number itself — it has to match this fingerprint, so '
            'it cannot be swapped after seeing who is in.',
            style: AppTextStyles.caption
                .copyWith(color: AppColors.textSecondary, height: 1.45),
          ),
          const SizedBox(height: 10),
          SelectableText(
            seedHash,
            style: AppTextStyles.caption.copyWith(
              fontFamily: 'monospace',
              color: AppColors.textPrimary,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _EndsNotice extends StatelessWidget {
  final CampaignStatus status;
  const _EndsNotice({required this.status});

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  @override
  Widget build(BuildContext context) {
    final ends = status.endsOn;
    if (ends == null) return const SizedBox.shrink();

    // The end date is in the copy from week one, deliberately: a prize that
    // quietly stops is worse than one that said when it would.
    return Text(
      'The weekly draw runs until ${ends.day} ${_months[ends.month - 1]} '
      '${ends.year}. Your streak keeps counting after that — it is what the '
      'whole thing is built on.',
      style: AppTextStyles.caption
          .copyWith(color: AppColors.textMuted, height: 1.45),
    );
  }
}
