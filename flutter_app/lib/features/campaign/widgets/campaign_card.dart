/// The weekly draw card on the home screen.
///
/// It sits below the momentum strip rather than inside it. The strip's badge
/// slot is ~10pt in a third-width column and already shows one of the restore
/// or freeze chips; a third contender would lose that contest on exactly the
/// days a user is closest to dropping their streak, and it could not carry a
/// prize figure or an upgrade CTA anyway.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/campaign_status.dart';
import '../providers/campaign_provider.dart';

class CampaignCard extends ConsumerWidget {
  const CampaignCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // valueOrNull, not value: AsyncValue.value rethrows when the provider is
    // in an error state, and this one reaches homeStatsProvider ->
    // materialsProvider, which legitimately fails offline with an empty
    // cache. That turned a missing campaign answer into a red crash box on
    // Home, which is the opposite of the guarantee below.
    final status = ref.watch(campaignStatusProvider).valueOrNull;

    // Nothing while it loads, and nothing outside the campaign. This card is
    // additive; it must never reserve space for an answer it does not have.
    if (status == null || !status.active) return const SizedBox.shrink();

    final copy = _CampaignCopy.of(status);

    return GestureDetector(
      onTap: () => context.push(copy.route),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: copy.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: copy.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(copy.icon, size: 19, color: copy.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    copy.title,
                    style: AppTextStyles.bodyMedium.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    copy.body,
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.textSecondary, height: 1.35),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right_rounded,
                size: 20, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}

/// What the card says, and where tapping it goes.
///
/// Driven off [CampaignStatus.blockedReason], whose precedence the server
/// decides — plan before streak, so a free user already studying enough is told
/// the true thing ("you just need a plan") rather than being sent back to
/// study more they do not need.
class _CampaignCopy {
  final String title;
  final String body;
  final IconData icon;
  final Color accent;
  final String route;

  const _CampaignCopy({
    required this.title,
    required this.body,
    required this.icon,
    required this.accent,
    required this.route,
  });

  static _CampaignCopy of(CampaignStatus s) {
    final prizes = s.prizes;
    final week = s.weekNumber == null ? 'this week' : 'week ${s.weekNumber}';

    switch (s.blockedReason) {
      case CampaignBlock.banned:
        // Nothing to sell and nothing to explain on a home screen.
        return const _CampaignCopy(
          title: 'Weekly draw',
          body: 'This account is not eligible for the weekly prize draw.',
          icon: Icons.emoji_events_outlined,
          accent: AppColors.textMuted,
          route: AppRoutes.campaign,
        );

      case CampaignBlock.cooldown:
        final until = s.cooldownUntil;
        final when =
            until == null ? 'in a couple of weeks' : 'on ${_shortDate(until)}';
        return _CampaignCopy(
          title: s.lastWonAmount == null
              ? 'You won recently'
              : 'You won ${prizes.money(s.lastWonAmount!)}',
          body: 'Past winners sit out two weeks — you can enter again $when.',
          icon: Icons.emoji_events_rounded,
          accent: AppColors.gold,
          route: AppRoutes.campaign,
        );

      case CampaignBlock.plan:
        // The conversion case, and the only one that goes to the paywall.
        final streakLine = s.streakAlive && s.daysToQualify == 0
            ? 'Your ${s.streak}-day streak already qualifies.'
            : 'Study ${s.minStreak} days in a row and add a plan to enter.';
        return _CampaignCopy(
          title: '${prizes.money(prizes.totalPool)} up for grabs in $week',
          body: '$streakLine Plans start at ₦1,200/week.',
          icon: Icons.workspace_premium_rounded,
          accent: AppColors.primary,
          route: AppRoutes.campaign,
        );

      case CampaignBlock.streak:
        final days = s.daysToQualify;
        return _CampaignCopy(
          title: days == 1
              ? "You're 1 day from $week's draw"
              : "You're $days days from $week's draw",
          body: s.studiedToday
              ? 'Keep the streak alive and you are in.'
              : 'Study today to keep the streak going.',
          icon: Icons.local_fire_department_rounded,
          accent: AppColors.streakFire,
          route: AppRoutes.campaign,
        );

      case null:
        final left = s.daysLeftInWeek;
        return _CampaignCopy(
          title: "You're in $week's draw",
          body: 'Top score takes ${prizes.money(prizes.topAmount)}. '
              '${left <= 0 ? 'Drawn soon.' : '$left ${left == 1 ? 'day' : 'days'} left.'}',
          icon: Icons.check_circle_rounded,
          accent: AppColors.success,
          route: AppRoutes.campaign,
        );
    }
  }

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String _shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';
}
