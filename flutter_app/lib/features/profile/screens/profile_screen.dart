import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/models/subscription_model.dart';
import '../../campaign/providers/campaign_provider.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../billing/screens/subscription_screen.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../achievements/models/badge_model.dart';
import '../../achievements/providers/achievements_provider.dart';
import '../../streak/providers/freeze_provider.dart';
import '../../streak/widgets/freeze_sheet.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_constants.dart';
import '../providers/profile_provider.dart';
import '../widgets/profile_ui.dart';
import 'edit_profile_screen.dart';

const _kWeekDays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  Future<void> _showUsernameDialog() async {
    final current = ref.read(profileStatsProvider).valueOrNull?.username ?? '';
    final ctrl = TextEditingController(text: current);
    final formKey = GlobalKey<FormState>();

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        bool saving = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Set Username'),
            content: Form(
              key: formKey,
              child: TextFormField(
                controller: ctrl,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  prefixText: '@',
                  hintText: 'yourname',
                  helperText:
                      '3–20 chars, lowercase letters, numbers, underscores',
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return 'Enter a username';
                  if (v.trim().length < 3) return 'At least 3 characters';
                  if (v.trim().length > 20) return 'Max 20 characters';
                  if (!RegExp(r'^[a-z0-9_]+$').hasMatch(v.trim())) {
                    return 'Only lowercase letters, numbers, underscores';
                  }
                  return null;
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (!formKey.currentState!.validate()) return;
                        setDialogState(() => saving = true);
                        try {
                          await updateUsername(ctrl.text.trim(), ref);
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                              content: Text(
                                e.toString().contains('duplicate')
                                    ? 'That username is already taken.'
                                    : e.toString(),
                              ),
                              backgroundColor: AppColors.error,
                            ));
                          }
                        } finally {
                          setDialogState(() => saving = false);
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save'),
              ),
            ],
          ),
        );
      },
    );
    ctrl.dispose();
  }

  void _openEditProfile() => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const EditProfileScreen()),
      );

  Future<void> _signOut() async {
    try {
      await ref.read(authProvider.notifier).signOut();
      if (mounted) context.go(AppRoutes.login);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              friendlyError(e, context: 'sign-out', action: 'sign you out')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider);
    final name = user?.userMetadata?['display_name'] as String? ?? 'Learner';
    final stats = ref.watch(profileStatsProvider);
    final s = stats.valueOrNull;

    final school = [
      if (s?.courseOfStudy != null) s!.courseOfStudy!,
      if (s?.school != null) s!.school!,
    ].join(' · ');

    return Scaffold(
      backgroundColor: AppColors.background,
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(profileStatsProvider);
          ref.invalidate(weeklyActivityProvider);
          ref.invalidate(achievementsProvider);
          await ref.read(profileStatsProvider.future);
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: ProfileHero(
                name: name,
                avatarUrl: s?.avatarUrl,
                // No username yet means no handle line — the nudge to set one
                // lives in the footer instead.
                handle: s?.username != null ? '@${s!.username}' : null,
                email: user?.email,
                subtitle: school.isEmpty ? null : school,
                bio: s?.bio,
                leading: const Text('Profile',
                    style: TextStyle(
                      fontFamily: AppTextStyles.displayFont,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    )),
                actions: [
                  HeroIconButton(
                    icon: Icons.edit_rounded,
                    tooltip: 'Edit profile',
                    onTap: _openEditProfile,
                  ),
                  HeroIconButton(
                    icon: Icons.settings_rounded,
                    tooltip: 'Settings',
                    onTap: () => context.push('/profile/settings'),
                  ),
                ],
                badge: const _PlanBadge(),
                avatarOverlay: GestureDetector(
                  onTap: _openEditProfile,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: const Icon(Icons.camera_alt_rounded,
                        color: AppColors.textPrimary, size: 12),
                  ),
                ),
                stats: [
                  ProfileStat(
                      value: '${s?.streak ?? 0}',
                      label: 'Day streak',
                      icon: Icons.local_fire_department_rounded),
                  ProfileStat(
                      value: s?.xpFormatted ?? '0',
                      label: 'Total XP',
                      icon: Icons.emoji_events_rounded),
                  ProfileStat(
                      value: '${s?.materialsCount ?? 0}',
                      label: 'Materials',
                      icon: Icons.menu_book_rounded),
                ],
                footer: _HeroFooter(
                  hasUsername: s?.username != null,
                  streak: s?.streak ?? 0,
                  onSetUsername: _showUsernameDialog,
                ),
              ),
            ),

            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  const _WeeklyActivityCard(),
                  const SizedBox(height: 12),
                  _BadgeCard(
                      onViewAll: () => context.push(AppRoutes.achievements)),
                  const SizedBox(height: 24),

                  const ProfileSectionLabel('Your learning'),
                  ProfileMenuGroup(rows: [
                    ProfileMenuRow(
                      icon: Icons.school_rounded,
                      label: 'Subjects',
                      onTap: () => context.push(AppRoutes.onboardingSubject),
                    ),
                    ProfileMenuRow(
                      icon: Icons.military_tech_rounded,
                      label: 'Achievements',
                      color: AppColors.gold,
                      onTap: () => context.push(AppRoutes.achievements),
                    ),
                    ProfileMenuRow(
                      icon: Icons.bar_chart_rounded,
                      label: 'Statistics',
                      color: AppColors.info,
                      onTap: () async {
                        final allowed =
                            await UpgradeGuard.checkAnalytics(context, ref);
                        if (!allowed || !context.mounted) return;
                        context.push(AppRoutes.analytics);
                      },
                    ),
                  ]),
                  const SizedBox(height: 24),

                  const ProfileSectionLabel('Account'),
                  ProfileMenuGroup(rows: [
                    const _SubscriptionMenuRow(),
                    const _WeeklyDrawMenuRow(),
                    ProfileMenuRow(
                      icon: Icons.card_giftcard_rounded,
                      label: 'Invite friends',
                      color: AppColors.accent,
                      onTap: () => context.push(AppRoutes.referrals),
                    ),
                    ProfileMenuRow(
                      icon: Icons.notifications_outlined,
                      label: 'Notifications',
                      onTap: () => context.push('/profile/settings'),
                    ),
                  ]),
                  const SizedBox(height: 24),

                  const ProfileSectionLabel('Support'),
                  ProfileMenuGroup(rows: [
                    ProfileMenuRow(
                      icon: Icons.chat_bubble_outline_rounded,
                      label: 'Send Feedback',
                      onTap: () => context.push(AppRoutes.feedback),
                    ),
                    ProfileMenuRow(
                      icon: Icons.help_outline_rounded,
                      label: 'Help & Support',
                      onTap: () => launchUrl(
                        Uri.parse(AppConstants.supportUrl),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 24),

                  ProfileMenuGroup(rows: [
                    ProfileMenuRow(
                      icon: Icons.logout_rounded,
                      label: 'Sign Out',
                      color: AppColors.error,
                      danger: true,
                      onTap: _signOut,
                    ),
                  ]),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Hero footer: streak freeze + the username nudge ───────────────────────────

/// Both of these are prompts rather than permanent furniture, so they live
/// under the stat rail and disappear once they no longer apply.
class _HeroFooter extends ConsumerWidget {
  final bool hasUsername;
  final int streak;
  final VoidCallback onSetUsername;

  const _HeroFooter({
    required this.hasUsername,
    required this.streak,
    required this.onSetUsername,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final freeze = ref.watch(freezeStateProvider).valueOrNull;
    final showFreeze = freeze != null && !freeze.isLocked;

    if (!showFreeze && hasUsername) return const SizedBox.shrink();

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (showFreeze)
          ProfilePill(
            onGradient: true,
            icon: freeze.isFrozen
                ? Icons.shield_rounded
                : freeze.isUnlimited
                    ? Icons.all_inclusive_rounded
                    : Icons.shield_outlined,
            label: freeze.isFrozen
                ? 'Streak protected'
                : freeze.isUnlimited
                    ? 'Unlimited freezes'
                    : '${freeze.freezesRemaining} streak freezes',
            color: AppColors.info,
            onTap: () => showFreezeSheet(
              context: context,
              ref: ref,
              streak: streak,
              studiedToday: false,
            ),
          ),
        if (!hasUsername)
          ProfilePill(
            onGradient: true,
            icon: Icons.alternate_email_rounded,
            label: 'Set a username',
            color: AppColors.accent,
            onTap: onSetUsername,
          ),
      ],
    );
  }
}

// ── Weekly activity ───────────────────────────────────────────────────────────

class _WeeklyActivityCard extends ConsumerWidget {
  const _WeeklyActivityCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(weeklyActivityProvider);
    final total = activity.valueOrNull?.fold<int>(0, (a, b) => a + b) ?? 0;

    return ProfileCard(
      title: 'This week',
      trailing: Text(
        total == 1 ? '1 review' : '$total reviews',
        style: AppTextStyles.labelMedium.copyWith(color: AppColors.primary),
      ),
      child: SizedBox(
        height: 104,
        child: activity.when(
          loading: () =>
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          error: (_, __) => Center(
            child: Text('Could not load activity',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary)),
          ),
          data: (counts) {
            final max = counts.reduce((a, b) => a > b ? a : b);
            final today = DateTime.now().weekday - 1; // 0=Mon
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(
                7,
                (i) => Expanded(
                  child: _Bar(
                    fraction: max == 0 ? 0 : counts[i] / max,
                    day: _kWeekDays[i],
                    highlighted: i == today,
                    count: counts[i],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  final double fraction;
  final String day;
  final bool highlighted;
  final int count;

  const _Bar({
    required this.fraction,
    required this.day,
    required this.count,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final empty = count == 0;

    return Tooltip(
      message: count == 1 ? '1 review' : '$count reviews',
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            empty ? '' : '$count',
            style: AppTextStyles.caption.copyWith(
              color: highlighted ? AppColors.primary : AppColors.textMuted,
              fontWeight: highlighted ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          // The bar takes whatever height the two labels leave over, so the
          // column can't overflow when the caption font grows (text scaling,
          // or a different platform's line height).
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                final available =
                    constraints.maxHeight.isFinite ? constraints.maxHeight : 62.0;
                // Empty days keep a 4px stub so the week reads as a row of
                // days rather than a chart with holes in it.
                final barHeight = empty
                    ? 4.0
                    : (8 + (available - 8).clamp(0.0, double.infinity) * fraction);
                return Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeOutCubic,
                    width: 22,
                    height: barHeight.clamp(0.0, available),
                    decoration: BoxDecoration(
                      gradient: highlighted && !empty
                          ? AppColors.primaryGradient
                          : null,
                      color: highlighted && !empty
                          ? null
                          : empty
                              ? AppColors.border
                              : AppColors.primary.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Text(
            day,
            style: AppTextStyles.caption.copyWith(
              color: highlighted ? AppColors.primary : AppColors.textMuted,
              fontWeight: highlighted ? FontWeight.w800 : null,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Badges ────────────────────────────────────────────────────────────────────

class _BadgeCard extends ConsumerWidget {
  final VoidCallback onViewAll;
  const _BadgeCard({required this.onViewAll});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final earnedIds =
        ref.watch(achievementsProvider).valueOrNull?.map((b) => b.badgeId).toSet() ??
            {};
    final earned = earnedIds.length;

    return ProfileCard(
      title: 'Badges',
      trailing: GestureDetector(
        onTap: onViewAll,
        child: Row(
          children: [
            Text('View all',
                style: AppTextStyles.labelMedium
                    .copyWith(color: AppColors.primary)),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: AppColors.primary),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: allBadges.isEmpty ? 0 : earned / allBadges.length,
                    minHeight: 6,
                    backgroundColor: AppColors.surfaceVariant,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(AppColors.gold),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text('$earned/${allBadges.length}',
                  style: AppTextStyles.labelMedium
                      .copyWith(color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: allBadges.map((def) {
              final has = earnedIds.contains(def.id);
              return Tooltip(
                message: def.title,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: has
                        ? def.color.withValues(alpha: 0.14)
                        : AppColors.surfaceVariant,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: has
                          ? def.color.withValues(alpha: 0.35)
                          : Colors.transparent,
                    ),
                  ),
                  child: Icon(
                    def.icon,
                    size: 20,
                    color: has
                        ? def.color
                        : AppColors.textMuted.withValues(alpha: 0.45),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

// ── Plan badge shown beside the name ──────────────────────────────────────────

class _PlanBadge extends ConsumerWidget {
  const _PlanBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sub = ref.watch(subscriptionProvider);
    final (label, color) = switch (sub.plan) {
      PlanTier.premium => ('Premium', AppColors.gold),
      PlanTier.standard => ('Standard', AppColors.primary),
      PlanTier.free => ('Free', AppColors.textMuted),
    };

    return ProfilePill(
      icon: Icons.workspace_premium,
      label: label,
      color: color,
      onGradient: true,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
      ),
    );
  }
}

// ── Subscription row with a live plan chip ────────────────────────────────────

/// Where the weekly draw lives now that Home no longer carries a card for it.
///
/// The chip is the point: a user who opens Profile to check whether they are
/// in this week's draw gets the answer without tapping anything. It renders
/// nothing at all outside a running campaign, so it disappears on 29 Nov
/// without anyone editing this file.
class _WeeklyDrawMenuRow extends ConsumerWidget {
  const _WeeklyDrawMenuRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // valueOrNull: this provider sequences behind home stats, which fail
    // offline with an empty cache. A missing answer hides the row; it must
    // never take Profile down with it.
    final status = ref.watch(campaignStatusProvider).valueOrNull;
    if (status == null || !status.active) return const SizedBox.shrink();

    final eligible = status.blockedReason == null;

    return ProfileMenuRow(
      icon: Icons.emoji_events_rounded,
      label: 'Weekly draw',
      color: AppColors.gold,
      // Straight to the full eligibility page — streak progress, prize tiers
      // and the rules — rather than the sheet. The sheet exists to interrupt;
      // a menu row the user chose to tap should just take them there.
      onTap: () => context.push(AppRoutes.campaign),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: eligible
              ? AppColors.success.withValues(alpha: 0.1)
              : AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          eligible ? "You're in" : 'Not yet',
          style: TextStyle(
            fontFamily: AppTextStyles.bodyFont,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: eligible ? AppColors.success : AppColors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _SubscriptionMenuRow extends ConsumerWidget {
  const _SubscriptionMenuRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sub = ref.watch(subscriptionProvider);

    return ProfileMenuRow(
      icon: Icons.workspace_premium,
      label: 'Subscription',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: sub.isPaid
              ? AppColors.primary.withValues(alpha: 0.1)
              : AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          sub.planDisplayName,
          style: TextStyle(
            fontFamily: AppTextStyles.bodyFont,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: sub.isPaid ? AppColors.primary : AppColors.textMuted,
          ),
        ),
      ),
    );
  }
}
