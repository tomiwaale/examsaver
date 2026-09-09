import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:timeago/timeago.dart' as timeago;
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../profile/widgets/profile_ui.dart';
import '../providers/social_provider.dart';
import '../providers/user_profile_provider.dart';
import '../../challenge/widgets/challenge_entry_sheet.dart';
import '../../messages/providers/messages_provider.dart';
import '../../messages/utils/open_chat.dart';

class UserProfileScreen extends ConsumerWidget {
  final String userId;
  const UserProfileScreen({super.key, required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(userProfileDataProvider(userId));

    return Scaffold(
      backgroundColor: AppColors.background,
      body: profileAsync.when(
        loading: () => const _CenteredOnGradient(
          child: CircularProgressIndicator(color: Colors.white),
        ),
        error: (e, _) => _CenteredOnGradient(
          child: Text('Could not load profile.',
              style: AppTextStyles.bodyMedium.copyWith(color: Colors.white)),
        ),
        data: (profile) {
          if (profile == null) {
            return _CenteredOnGradient(
              child: Text('User not found.',
                  style:
                      AppTextStyles.bodyMedium.copyWith(color: Colors.white)),
            );
          }
          return _ProfileBody(profile: profile, userId: userId);
        },
      ),
    );
  }
}

/// Loading and error states keep the gradient behind them so the screen does
/// not flash white before the hero arrives.
class _CenteredOnGradient extends StatelessWidget {
  final Widget child;
  const _CenteredOnGradient({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(gradient: AppColors.primaryGradient),
      child: SafeArea(
        child: Stack(
          children: [
            Positioned(
              top: 4,
              left: 12,
              child: HeroIconButton(
                icon: Icons.arrow_back_rounded,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
            Center(child: child),
          ],
        ),
      ),
    );
  }
}

// ── Body ──────────────────────────────────────────────────────────────────────

class _ProfileBody extends ConsumerStatefulWidget {
  final UserProfileData profile;
  final String userId;
  const _ProfileBody({required this.profile, required this.userId});

  @override
  ConsumerState<_ProfileBody> createState() => _ProfileBodyState();
}

class _ProfileBodyState extends ConsumerState<_ProfileBody> {
  late bool _isFollowing;
  bool _inProgress = false;

  @override
  void initState() {
    super.initState();
    _isFollowing = widget.profile.isFollowing;
  }

  void _showChallengeModeSheet(
    BuildContext context, {
    required String userId,
    required String displayName,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: const BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 20),
              Text('Challenge $displayName',
                  style: AppTextStyles.headingMedium),
              const SizedBox(height: 6),
              Text('Choose a challenge mode',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary)),
              const SizedBox(height: 24),
              _ChallengeModeOption(
                icon: Icons.person_rounded,
                title: '1-on-1 Challenge',
                subtitle: 'Private duel — sends them a direct invite',
                onTap: () {
                  Navigator.of(context).pop();
                  showChallengeEntrySheet(
                    context: context,
                    opponentId: userId,
                    opponentName: displayName,
                  );
                },
              ),
              const SizedBox(height: 12),
              _ChallengeModeOption(
                icon: Icons.groups_rounded,
                title: 'Multiplayer Room',
                subtitle: 'Create a room — others can join too',
                onTap: () {
                  Navigator.of(context).pop();
                  context.push(
                    '/room/setup'
                    '?inviteeId=$userId'
                    '&inviteeName=${Uri.encodeComponent(displayName)}',
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleFollow() async {
    setState(() => _inProgress = true);
    try {
      if (_isFollowing) {
        await unfollowUser(widget.userId, ref);
      } else {
        await followUser(widget.userId, ref);
      }
      // Invalidate so counts refresh on next visit
      ref.invalidate(userProfileDataProvider(widget.userId));
      // Following back can unlock messaging.
      ref.invalidate(canMessageProvider(widget.userId));
      if (mounted) setState(() => _isFollowing = !_isFollowing);
    } finally {
      if (mounted) setState(() => _inProgress = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final canMessage =
        ref.watch(canMessageProvider(widget.userId)).valueOrNull == true;

    final school = [
      if (p.courseOfStudy != null) p.courseOfStudy!,
      if (p.school != null) p.school!,
    ].join(' · ');

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProfileHero(
            name: p.displayName,
            avatarUrl: p.avatarUrl,
            subtitle: school.isEmpty ? null : school,
            bio: p.bio,
            leading: HeroIconButton(
              icon: Icons.arrow_back_rounded,
              onTap: () => Navigator.of(context).maybePop(),
            ),
            stats: [
              ProfileStat(
                  value: '${p.followerCount}',
                  label: 'Followers',
                  icon: Icons.group_rounded),
              ProfileStat(
                  value: '${p.followingCount}',
                  label: 'Following',
                  icon: Icons.person_add_alt_1_rounded),
              ProfileStat(
                  value: '${p.streak}',
                  label: 'Day streak',
                  icon: Icons.local_fire_department_rounded),
              ProfileStat(
                  value: p.xpFormatted,
                  label: 'XP',
                  icon: Icons.emoji_events_rounded),
            ],
            footer: Column(
              children: [
                Row(
                  children: [
                    // Following is the done state, so it steps back to the
                    // translucent treatment and lets Follow own the accent.
                    Expanded(
                      child: _isFollowing
                          ? _HeroActionButton(
                              label: 'Following',
                              icon: Icons.check_rounded,
                              loading: _inProgress,
                              onTap: _inProgress ? null : _toggleFollow,
                            )
                          : ExamSaverButton(
                              label: 'Follow',
                              variant: ExamSaverButtonVariant.accent,
                              icon: Icons.person_add_alt_1_rounded,
                              loading: _inProgress,
                              onTap: _inProgress ? null : _toggleFollow,
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _HeroActionButton(
                        label: 'Challenge',
                        icon: Icons.sports_esports_rounded,
                        onTap: () => _showChallengeModeSheet(
                          context,
                          userId: widget.userId,
                          displayName: p.displayName,
                        ),
                      ),
                    ),
                  ],
                ),
                // Messaging is mutual-follow only, so this appears once they
                // follow back.
                if (canMessage) ...[
                  const SizedBox(height: 10),
                  _HeroActionButton(
                    label: 'Message',
                    icon: Icons.chat_bubble_outline_rounded,
                    onTap: () => openChatWithUser(
                      context,
                      ref,
                      widget.userId,
                      title: p.displayName,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
            child: _ActivitySection(
                userId: widget.userId, firstName: _firstName(p.displayName)),
          ),
        ],
      ),
    );
  }

  static String _firstName(String displayName) {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) return 'They';
    return trimmed.split(RegExp(r'\s+')).first;
  }
}

// ── Activity section ──────────────────────────────────────────────────────────

class _ActivitySection extends ConsumerWidget {
  final String userId;
  final String firstName;
  const _ActivitySection({required this.userId, required this.firstName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activityAsync = ref.watch(userActivityProvider(userId));

    return ProfileCard(
      title: 'Recent activity',
      child: activityAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
        error: (_, __) => Text(
          'Could not load activity.',
          style:
              AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
        ),
        data: (items) {
          if (items.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No recent activity.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary)),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < items.length; i++)
                _ActivityRow(item: items[i], isLast: i == items.length - 1),
              const SizedBox(height: 6),
              // Says out loud what the missing titles mean, so the sparse rows
              // read as a deliberate boundary rather than a broken feed.
              Row(
                children: [
                  const Icon(Icons.lock_outline_rounded,
                      size: 12, color: AppColors.textMuted),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      "What $firstName studies stays private — you only see "
                      'that they showed up.',
                      style: AppTextStyles.caption,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  final UserActivityItem item;
  final bool isLast;
  const _ActivityRow({required this.item, required this.isLast});

  /// Every label is deliberately generic: the activity row knows which material
  /// or study set it came from, and that never reaches another user's screen.
  static _ActivityMeta _meta(String type) {
    switch (type) {
      case 'flashcard_completed':
        return const _ActivityMeta(Icons.style_rounded, AppColors.primary,
            'Reviewed a flashcard set');
      case 'quiz_completed':
        return const _ActivityMeta(
            Icons.quiz_rounded, AppColors.info, 'Completed an MCQ quiz');
      case 'material_uploaded':
        return const _ActivityMeta(
            Icons.upload_file_rounded, AppColors.success, 'Added a material');
      case 'streak_milestone':
        return const _ActivityMeta(Icons.local_fire_department_rounded,
            AppColors.streakFire, 'Hit a streak milestone');
      default:
        return _ActivityMeta(
            Icons.star_rounded, AppColors.textMuted, type.replaceAll('_', ' '));
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _meta(item.type);

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 4 : 12),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: m.color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(m.icon, color: m.color, size: 17),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(m.label,
                style: AppTextStyles.bodyMedium
                    .copyWith(color: AppColors.textPrimary)),
          ),
          Text(
            timeago.format(item.createdAt, locale: 'en_short'),
            style: AppTextStyles.caption.copyWith(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _ActivityMeta {
  final IconData icon;
  final Color color;
  final String label;
  const _ActivityMeta(this.icon, this.color, this.label);
}

// ── Hero action button ────────────────────────────────────────────────────────

/// Translucent button sized to match [ExamSaverButton], for use on the hero's
/// gradient where the light-grey ghost variant would read as a second CTA.
class _HeroActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool loading;

  const _HeroActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: loading ? null : onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
          ),
          child: Center(
            child: loading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: Colors.white),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.buttonText
                              .copyWith(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

// ── Challenge mode picker tile ─────────────────────────────────────────────────

class _ChallengeModeOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ChallengeModeOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: AppColors.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppTextStyles.headingSmall),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textSecondary)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
