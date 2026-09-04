import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/models/subscription_model.dart';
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

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider);
    final name = user?.userMetadata?['display_name'] as String? ?? 'Learner';
    final stats = ref.watch(profileStatsProvider);

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Profile', style: AppTextStyles.headingLarge),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_rounded),
                          tooltip: 'Edit profile',
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const EditProfileScreen()),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.settings_rounded),
                          onPressed: () => context.push('/profile/settings'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    // Avatar
                    Stack(
                      children: [
                        CircleAvatar(
                          radius: 48,
                          backgroundColor:
                              AppColors.primaryLight.withValues(alpha: 0.2),
                          backgroundImage: stats.valueOrNull?.avatarUrl != null
                              ? CachedNetworkImageProvider(
                                  stats.valueOrNull!.avatarUrl!)
                              : null,
                          child: stats.valueOrNull?.avatarUrl == null
                              ? Text(
                                  name[0].toUpperCase(),
                                  style: AppTextStyles.displayLarge
                                      .copyWith(color: AppColors.primary),
                                )
                              : null,
                        ),
                        Positioned(
                          bottom: 2,
                          right: 2,
                          child: GestureDetector(
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => const EditProfileScreen()),
                            ),
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: AppColors.background, width: 2),
                              ),
                              child: const Icon(Icons.camera_alt_rounded,
                                  color: Colors.white, size: 13),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(name, style: AppTextStyles.headingMedium),
                    stats.maybeWhen(
                          data: (s) => s.username != null
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    '@${s.username}',
                                    style: AppTextStyles.bodySmall
                                        .copyWith(color: AppColors.primary),
                                  ),
                                )
                              : GestureDetector(
                                  onTap: () => _showUsernameDialog(),
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      'Set a username',
                                      style: AppTextStyles.bodySmall.copyWith(
                                          color: AppColors.primary,
                                          decoration: TextDecoration.underline),
                                    ),
                                  ),
                                ),
                          orElse: () => const SizedBox.shrink(),
                        ),
                    Text(
                      user?.email ?? '',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textMuted),
                    ),
                    // Bio
                    if (stats.valueOrNull?.bio != null &&
                        stats.valueOrNull!.bio!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        stats.valueOrNull!.bio!,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                    // School / Course
                    if (stats.valueOrNull?.school != null ||
                        stats.valueOrNull?.courseOfStudy != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.school_rounded,
                              size: 13, color: AppColors.textMuted),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              [
                                if (stats.valueOrNull?.courseOfStudy != null)
                                  stats.valueOrNull!.courseOfStudy!,
                                if (stats.valueOrNull?.school != null)
                                  stats.valueOrNull!.school!,
                              ].join(' · '),
                              style: AppTextStyles.caption
                                  .copyWith(color: AppColors.textMuted),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    const _PlanBadge(),
                    const SizedBox(height: 20),
                    // Stats row
                    stats.when(
                          loading: () => const SizedBox(
                            height: 80,
                            child: Center(child: CircularProgressIndicator()),
                          ),
                          error: (_, __) => const SizedBox.shrink(),
                          data: (stats) {
                            final freeze =
                                ref.watch(freezeStateProvider).valueOrNull;
                            return Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _StatBox(
                                    value: '${stats.streak}',
                                    label: 'Day Streak',
                                    icon: Icons.local_fire_department_rounded,
                                    color: AppColors.streakFire),
                                _StatBox(
                                    value: stats.xpFormatted,
                                    label: 'Total XP',
                                    icon: Icons.emoji_events_rounded,
                                    color: AppColors.gold),
                                // Freeze shield box — tappable if unlocked
                                if (freeze != null && !freeze.isLocked)
                                  GestureDetector(
                                    onTap: () => showFreezeSheet(
                                      context: context,
                                      ref: ref,
                                      streak: stats.streak,
                                      studiedToday: false,
                                    ),
                                    child: _StatBox(
                                      value: freeze.isFrozenToday
                                          ? '✓'
                                          : freeze.isUnlimited
                                              ? '∞'
                                              : '×${freeze.freezesRemaining}',
                                      label: freeze.isFrozenToday
                                          ? 'Protected'
                                          : 'Freezes',
                                      icon: freeze.isFrozenToday
                                          ? Icons.shield_rounded
                                          : freeze.isUnlimited
                                              ? Icons.all_inclusive_rounded
                                              : Icons.shield_outlined,
                                      color: freeze.isFrozenToday
                                          ? AppColors.info
                                          : freeze.hasFreeze
                                              ? AppColors.primary
                                              : AppColors.textMuted,
                                    ),
                                  )
                                else
                                  _StatBox(
                                      value: '${stats.materialsCount}',
                                      label: 'Materials',
                                      icon: Icons.menu_book_rounded,
                                      color: AppColors.primary),
                              ],
                            );
                          },
                        ),
                  ],
                ),
              ),
            ),

            // Weekly activity chart — real data from card_reviews
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  height: 140,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: ref.watch(weeklyActivityProvider).when(
                        loading: () => const Center(
                            child: CircularProgressIndicator(strokeWidth: 2)),
                        error: (_, __) => const Center(
                            child: Text('Could not load activity')),
                        data: (counts) {
                          final max = counts.reduce((a, b) => a > b ? a : b);
                          final today = DateTime.now().weekday - 1; // 0=Mon
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Weekly Activity',
                                      style: AppTextStyles.labelLarge),
                                  Text(
                                    '${counts.reduce((a, b) => a + b)} reviews',
                                    style: AppTextStyles.caption,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Expanded(
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: List.generate(
                                      7,
                                      (i) => _Bar(
                                            height: max == 0
                                                ? 0.0
                                                : counts[i] / max,
                                            day: _kWeekDays[i],
                                            highlighted: i == today,
                                            count: counts[i],
                                          )),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 20)),

            // Badge strip
            SliverToBoxAdapter(
              child: _BadgeStrip(onViewAll: () => context.push(AppRoutes.achievements)),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 12)),

            // Menu items
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  const _SubscriptionMenuItem(),
                  _MenuItem(
                      icon: Icons.school_rounded,
                      label: 'Subjects',
                      onTap: () => context.push(AppRoutes.onboardingSubject)),
                  _MenuItem(
                      icon: Icons.military_tech_rounded,
                      label: 'Achievements',
                      onTap: () => context.push(AppRoutes.achievements)),
                  _MenuItem(
                      icon: Icons.notifications_outlined,
                      label: 'Notifications',
                      onTap: () => context.push('/profile/settings')),
                  _MenuItem(
                      icon: Icons.bar_chart_rounded,
                      label: 'Statistics',
                      onTap: () async {
                        final allowed =
                            await UpgradeGuard.checkAnalytics(context, ref);
                        if (!allowed || !context.mounted) return;
                        context.push(AppRoutes.analytics);
                      }),
                  _MenuItem(
                      icon: Icons.chat_bubble_outline_rounded,
                      label: 'Send Feedback',
                      onTap: () => context.push(AppRoutes.feedback)),
                  _MenuItem(
                      icon: Icons.help_outline_rounded,
                      label: 'Help & Support',
                      onTap: () => launchUrl(
                            Uri.parse(AppConstants.supportUrl),
                            mode: LaunchMode.externalApplication,
                          )),
                  _MenuItem(
                    icon: Icons.logout_rounded,
                    label: 'Sign Out',
                    color: AppColors.error,
                    onTap: () async {
                      try {
                        await ref.read(authProvider.notifier).signOut();
                        if (context.mounted) context.go(AppRoutes.login);
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(friendlyError(e,
                                context: 'sign-out', action: 'sign you out')),
                            backgroundColor: AppColors.error,
                          ),
                        );
                      }
                    },
                  ),
                ]),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        ),
      ),
    );
  }
}

// ── Badge strip shown on the profile page ────────────────────────────────────

class _BadgeStrip extends ConsumerWidget {
  final VoidCallback onViewAll;
  const _BadgeStrip({required this.onViewAll});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final earned = ref.watch(achievementsProvider);
    final earnedIds = earned.valueOrNull?.map((b) => b.badgeId).toSet() ?? {};
    final earnedCount = earnedIds.length;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Badges', style: AppTextStyles.labelLarge),
                  const SizedBox(height: 2),
                  Text(
                    '$earnedCount of ${allBadges.length} earned',
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            // Mini badge icons
            Row(
              children: allBadges.map((def) {
                final has = earnedIds.contains(def.id);
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: has
                          ? def.color.withValues(alpha: 0.15)
                          : AppColors.border.withValues(alpha: 0.4),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      def.icon,
                      size: 18,
                      color: has
                          ? def.color
                          : AppColors.textMuted.withValues(alpha: 0.4),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded,
                  color: AppColors.textMuted),
              onPressed: onViewAll,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  final String value;
  final String label;
  final IconData icon;
  final Color color;
  const _StatBox(
      {required this.value,
      required this.label,
      required this.icon,
      required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 76,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 6),
          Text(value, style: AppTextStyles.headingSmall.copyWith(color: color)),
          const SizedBox(height: 2),
          Text(label,
              style: AppTextStyles.caption, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  final double height;
  final String day;
  final bool highlighted;
  final int count;
  const _Bar(
      {required this.height,
      required this.day,
      required this.count,
      this.highlighted = false});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '$count reviews',
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            width: 22,
            height: height == 0 ? 4 : 44 * height,
            decoration: BoxDecoration(
              color: highlighted ? AppColors.primary : AppColors.surfaceVariant,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          const SizedBox(height: 4),
          Text(day,
              style: AppTextStyles.caption.copyWith(
                color: highlighted ? AppColors.primary : null,
                fontWeight: highlighted ? FontWeight.w700 : null,
              )),
        ],
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  const _MenuItem(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(icon, color: c, size: 22),
              const SizedBox(width: 14),
              Expanded(
                  child: Text(label,
                      style: AppTextStyles.labelLarge.copyWith(color: c))),
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.textMuted, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Plan badge shown under the user's name ────────────────────────────────────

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

    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.workspace_premium, size: 13, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Subscription menu item with live plan label ───────────────────────────────

class _SubscriptionMenuItem extends ConsumerWidget {
  const _SubscriptionMenuItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sub = ref.watch(subscriptionProvider);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const Icon(Icons.workspace_premium,
                  color: AppColors.primary, size: 22),
              const SizedBox(width: 14),
              const Expanded(
                child: Text('Subscription', style: AppTextStyles.labelLarge),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: sub.isPaid
                      ? AppColors.primary.withValues(alpha: 0.1)
                      : AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  sub.planDisplayName,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: sub.isPaid ? AppColors.primary : AppColors.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.textMuted, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
