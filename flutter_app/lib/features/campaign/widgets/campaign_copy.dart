/// The one description of where a user stands in the weekly draw.
library;

import 'package:flutter/material.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../models/campaign_status.dart';

/// What the draw prompt says, and where tapping it goes.
///
/// Driven off [CampaignStatus.blockedReason], whose precedence the server
/// decides — plan before streak, so a free user already studying enough is told
/// the true thing ("you just need a plan") rather than being sent back to
/// study more they do not need.
///
/// Lives apart from any one widget because three surfaces read it now: the
/// prompt sheet, the eligibility chip in Profile, and the campaign screen the
/// two of them open. They have to agree.
class CampaignCopy {
  final String title;
  final String body;
  final IconData icon;
  final Color accent;
  final String route;

  const CampaignCopy({
    required this.title,
    required this.body,
    required this.icon,
    required this.accent,
    required this.route,
  });

  static CampaignCopy of(CampaignStatus s) {
    final prizes = s.prizes;
    final week = s.weekNumber == null ? 'this week' : 'week ${s.weekNumber}';

    switch (s.blockedReason) {
      case CampaignBlock.banned:
        // Nothing to sell and nothing to explain on a home screen.
        return const CampaignCopy(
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
        return CampaignCopy(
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
        return CampaignCopy(
          title: '${prizes.money(prizes.totalPool)} up for grabs in $week',
          body: '$streakLine Plans start at ₦1,200/week.',
          icon: Icons.workspace_premium_rounded,
          accent: AppColors.primary,
          route: AppRoutes.campaign,
        );

      case CampaignBlock.streak:
        final days = s.daysToQualify;
        return CampaignCopy(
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
        return CampaignCopy(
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
