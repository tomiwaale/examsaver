import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart' show SharePlus, ShareParams;

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/badge_model.dart';
import '../providers/achievements_provider.dart';

class AchievementsScreen extends ConsumerWidget {
  const AchievementsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final earned = ref.watch(achievementsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Achievements'),
        backgroundColor: AppColors.background,
        elevation: 0,
      ),
      body: earned.when(
        loading: () =>
            const Center(child: CircularProgressIndicator()),
        error: (_, __) => const Center(child: Text('Could not load badges')),
        data: (earnedList) {
          final earnedIds = {for (final b in earnedList) b.badgeId: b};
          final earnedCount = earnedList.length;

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          AppColors.primary.withValues(alpha: 0.12),
                          AppColors.primaryLight.withValues(alpha: 0.06),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.military_tech_rounded,
                              color: AppColors.primary, size: 28),
                        ),
                        const SizedBox(width: 16),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$earnedCount of ${allBadges.length} earned',
                              style: AppTextStyles.headingSmall,
                            ),
                            Text(
                              earnedCount == allBadges.length
                                  ? 'All badges collected!'
                                  : '${allBadges.length - earnedCount} more to go',
                              style: AppTextStyles.bodySmall
                                  .copyWith(color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverGrid(
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    childAspectRatio: 0.85,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) {
                      final def = allBadges[i];
                      final userBadge = earnedIds[def.id];
                      return _BadgeCard(
                        definition: def,
                        userBadge: userBadge,
                      );
                    },
                    childCount: allBadges.length,
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 40)),
            ],
          );
        },
      ),
    );
  }
}

class _BadgeCard extends StatelessWidget {
  final BadgeDefinition definition;
  final UserBadge? userBadge;

  const _BadgeCard({required this.definition, this.userBadge});

  @override
  Widget build(BuildContext context) {
    final earned = userBadge != null;
    final color = earned ? definition.color : AppColors.textMuted;

    return GestureDetector(
      onTap: earned
          ? () => SharePlus.instance
              .share(ShareParams(text: definition.shareText))
          : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: earned
              ? color.withValues(alpha: 0.08)
              : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: earned
                ? color.withValues(alpha: 0.3)
                : AppColors.border,
            width: earned ? 1.5 : 1,
          ),
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Badge icon circle
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: color.withValues(alpha: earned ? 0.15 : 0.06),
                shape: BoxShape.circle,
              ),
              child: Icon(
                definition.icon,
                color: earned ? color : color.withValues(alpha: 0.4),
                size: 32,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              definition.title,
              style: AppTextStyles.labelLarge.copyWith(
                color: earned ? AppColors.textPrimary : AppColors.textMuted,
              ),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            if (earned)
              Text(
                DateFormat('MMM d, y').format(userBadge!.earnedAt.toLocal()),
                style: AppTextStyles.caption.copyWith(color: color),
                textAlign: TextAlign.center,
              )
            else
              Text(
                definition.description,
                style: AppTextStyles.caption
                    .copyWith(color: AppColors.textMuted),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            if (earned) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.share_rounded, size: 12, color: color),
                  const SizedBox(width: 4),
                  Text(
                    'Share',
                    style: AppTextStyles.caption.copyWith(color: color),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
