import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:timeago/timeago.dart' as timeago;
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../providers/social_provider.dart';
import '../providers/user_profile_provider.dart';
import '../../challenge/widgets/challenge_entry_sheet.dart';

class UserProfileScreen extends ConsumerWidget {
  final String userId;
  const UserProfileScreen({super.key, required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(userProfileDataProvider(userId));

    return Scaffold(
      appBar: AppBar(
        title: profileAsync.maybeWhen(
          data: (p) => Text(p?.displayName ?? ''),
          orElse: () => const SizedBox.shrink(),
        ),
        actions: [
          IconButton(
              icon: const Icon(Icons.more_vert_rounded), onPressed: () {}),
        ],
      ),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Text('Could not load profile.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary)),
        ),
        data: (profile) {
          if (profile == null) {
            return const Center(child: Text('User not found.'));
          }
          return _ProfileBody(profile: profile, userId: userId);
        },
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
      if (mounted) setState(() => _isFollowing = !_isFollowing);
    } finally {
      if (mounted) setState(() => _inProgress = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;

    return SingleChildScrollView(
      child: Column(
        children: [
          // ── Header ──────────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(24),
            color: AppColors.surface,
            child: Column(
              children: [
                CircleAvatar(
                  radius: 44,
                  backgroundColor:
                      AppColors.primaryLight.withValues(alpha: 0.2),
                  backgroundImage: p.avatarUrl != null
                      ? CachedNetworkImageProvider(p.avatarUrl!)
                      : null,
                  child: p.avatarUrl == null
                      ? Text(
                          p.displayName[0].toUpperCase(),
                          style: AppTextStyles.displayMedium
                              .copyWith(color: AppColors.primary),
                        )
                      : null,
                ),
                const SizedBox(height: 14),
                Text(p.displayName, style: AppTextStyles.headingMedium),
                if (p.bio != null && p.bio!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    p.bio!,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
                if (p.school != null || p.courseOfStudy != null) ...[
                  const SizedBox(height: 6),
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
                            if (p.courseOfStudy != null) p.courseOfStudy!,
                            if (p.school != null) p.school!,
                          ].join(' · '),
                          style: AppTextStyles.caption
                              .copyWith(color: AppColors.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),

                // Stats
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _StatItem(value: '${p.followingCount}', label: 'Following'),
                    _StatItem(value: '${p.followerCount}', label: 'Followers'),
                    _StatItem(value: '${p.streak}', label: 'Day Streak'),
                    _StatItem(value: p.xpFormatted, label: 'XP'),
                  ],
                ),
                const SizedBox(height: 20),

                // Follow / Challenge buttons
                Row(
                  children: [
                    Expanded(
                      child: ExamSaverButton(
                        label: _isFollowing ? 'Following' : 'Follow',
                        variant: _isFollowing
                            ? ExamSaverButtonVariant.ghost
                            : ExamSaverButtonVariant.primary,
                        loading: _inProgress,
                        onTap: _inProgress ? null : _toggleFollow,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ExamSaverButton(
                        label: 'Challenge',
                        variant: ExamSaverButtonVariant.outline,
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
              ],
            ),
          ),

          const SizedBox(height: 20),

          // ── Recent Activity ──────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Recent Activity',
                    style: AppTextStyles.headingSmall),
                const SizedBox(height: 12),
                _ActivitySection(userId: widget.userId),
              ],
            ),
          ),
          const SizedBox(height: 80),
        ],
      ),
    );
  }
}

// ── Activity section ──────────────────────────────────────────────────────────

class _ActivitySection extends ConsumerWidget {
  final String userId;
  const _ActivitySection({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activityAsync = ref.watch(userActivityProvider(userId));

    return activityAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => const SizedBox.shrink(),
      data: (items) {
        if (items.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('No recent activity.',
                style: TextStyle(color: AppColors.textSecondary)),
          );
        }
        return Column(
          children: items.map((item) => _ActivityRow(item: item)).toList(),
        );
      },
    );
  }
}

class _ActivityRow extends StatelessWidget {
  final UserActivityItem item;
  const _ActivityRow({required this.item});

  static _ActivityMeta _meta(String type) {
    switch (type) {
      case 'flashcard_completed':
        return const _ActivityMeta(Icons.style_rounded, AppColors.primary,
            'Completed a flashcard set');
      case 'quiz_completed':
        return const _ActivityMeta(
            Icons.quiz_rounded, AppColors.info, 'Completed an MCQ quiz');
      case 'material_uploaded':
        return const _ActivityMeta(Icons.upload_file_rounded, AppColors.success,
            'Added a new material');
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
    final title = (item.metadata['title'] as String?)?.isNotEmpty == true
        ? item.metadata['title'] as String
        : m.label;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: m.color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(m.icon, color: m.color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(title,
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textPrimary)),
          ),
          Text(
            timeago.format(item.createdAt),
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

// ── Stat item ─────────────────────────────────────────────────────────────────

class _StatItem extends StatelessWidget {
  final String value;
  final String label;
  const _StatItem({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(value,
            style:
                AppTextStyles.headingSmall.copyWith(color: AppColors.primary)),
        const SizedBox(height: 2),
        Text(label, style: AppTextStyles.caption),
      ],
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
