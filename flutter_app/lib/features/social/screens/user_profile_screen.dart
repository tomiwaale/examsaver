import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timeago/timeago.dart' as timeago;
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/quizify_button.dart';
import '../providers/social_provider.dart';
import '../providers/user_profile_provider.dart';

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
                  child: Text(
                    p.displayName[0].toUpperCase(),
                    style: AppTextStyles.displayMedium
                        .copyWith(color: AppColors.primary),
                  ),
                ),
                const SizedBox(height: 14),
                Text(p.displayName, style: AppTextStyles.headingMedium),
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
                      child: QuizifyButton(
                        label: _isFollowing ? 'Following' : 'Follow',
                        variant: _isFollowing
                            ? QuizifyButtonVariant.ghost
                            : QuizifyButtonVariant.primary,
                        loading: _inProgress,
                        onTap: _inProgress ? null : _toggleFollow,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: QuizifyButton(
                        label: 'Challenge',
                        variant: QuizifyButtonVariant.outline,
                        icon: Icons.sports_esports_rounded,
                        onTap: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Open one of your saved study sets and use Challenge to invite this friend.',
                              ),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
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
