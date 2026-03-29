import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:percent_indicator/circular_percent_indicator.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../auth/providers/auth_provider.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';
import '../providers/home_provider.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final displayName =
        user?.userMetadata?['display_name'] as String? ?? 'Learner';
    final firstName = displayName.split(' ').first;

    final statsAsync = ref.watch(homeStatsProvider);
    final materialsAsync = ref.watch(materialsProvider);

    final streak = statsAsync.valueOrNull?.streak ?? 0;
    final allMaterials = materialsAsync.valueOrNull ?? [];
    final readyMaterials =
        allMaterials.where((m) => m.isReady).toList();
    final recentMaterials = allMaterials.take(4).toList();

    // Daily target: ready materials out of a goal of 5
    const dailyGoal = 5;
    final readyCount = readyMaterials.length.clamp(0, dailyGoal);
    final targetPercent = dailyGoal > 0 ? readyCount / dailyGoal : 0.0;

    // Upcoming review: 2 most recent ready materials
    final upcomingReview = readyMaterials.take(2).toList();

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/materials/add'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add_rounded),
      ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // App bar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: 20, vertical: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.bolt_rounded,
                              color: Colors.white, size: 18),
                        ),
                        const SizedBox(width: 8),
                        Text('Quizify',
                            style: AppTextStyles.headingSmall
                                .copyWith(color: AppColors.primary)),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.notifications_outlined,
                          color: AppColors.textPrimary),
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),

            // Greeting card
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withValues(alpha: 0.25),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_greeting()},\n$firstName!',
                        style: AppTextStyles.displayMedium
                            .copyWith(color: Colors.white),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Ready to master your knowledge today?',
                        style:
                            TextStyle(color: Colors.white70, fontSize: 14),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.local_fire_department_rounded,
                                color: AppColors.streakFire, size: 18),
                            const SizedBox(width: 6),
                            Text(
                              streak == 0
                                  ? 'Start your streak!'
                                  : '$streak Day Streak 🔥',
                              style: AppTextStyles.labelLarge
                                  .copyWith(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 24)),

            // Daily target
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      CircularPercentIndicator(
                        radius: 42,
                        lineWidth: 7,
                        percent: targetPercent.clamp(0.0, 1.0),
                        center: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '$readyCount/$dailyGoal',
                              style: AppTextStyles.headingSmall
                                  .copyWith(color: AppColors.primary),
                            ),
                            Text('READY',
                                style: AppTextStyles.overline
                                    .copyWith(color: AppColors.textMuted)),
                          ],
                        ),
                        progressColor: AppColors.accent,
                        backgroundColor: AppColors.surfaceVariant,
                        circularStrokeCap: CircularStrokeCap.round,
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Materials Ready',
                                style: AppTextStyles.headingSmall),
                            const SizedBox(height: 6),
                            Text(
                              readyCount >= dailyGoal
                                  ? 'All $dailyGoal materials processed! 🎉'
                                  : '${dailyGoal - readyCount} more to reach your goal',
                              style: AppTextStyles.bodySmall.copyWith(
                                  color: AppColors.textSecondary),
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: targetPercent.clamp(0.0, 1.0),
                                minHeight: 6,
                                backgroundColor: AppColors.surfaceVariant,
                                valueColor: const AlwaysStoppedAnimation(
                                    AppColors.accent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 28)),

            // Empty state CTA — shown only when there are no materials at all
            if (materialsAsync.hasValue && allMaterials.isEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _GetStartedCard(
                    onTap: () => context.push('/materials/add'),
                  ),
                ),
              ),
            ] else ...[
              // Upcoming Review
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Ready to Study',
                          style: AppTextStyles.headingMedium),
                      TextButton(
                        onPressed: () => context.go(AppRoutes.practice),
                        child: const Text('View All'),
                      ),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),

              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: materialsAsync.when(
                    loading: () => const _SectionSkeleton(),
                    error: (_, __) => const SizedBox.shrink(),
                    data: (_) {
                      if (upcomingReview.isEmpty) {
                        return _EmptySection(
                          message: 'Upload a document to start studying',
                          onTap: () => context.push('/materials/add'),
                        );
                      }
                      return Column(
                        children: [
                          for (int i = 0; i < upcomingReview.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _ReviewCard(
                              material: upcomingReview[i],
                              onTap: () => context
                                  .push('/materials/${upcomingReview[i].id}'),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),

              const SliverToBoxAdapter(child: SizedBox(height: 28)),

              // Recent Materials
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Recent Materials',
                          style: AppTextStyles.headingMedium),
                      TextButton(
                        onPressed: () => context.go(AppRoutes.materials),
                        child: const Text('See All'),
                      ),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),

              SliverToBoxAdapter(
                child: SizedBox(
                  height: 180,
                  child: materialsAsync.when(
                    loading: () => const Center(
                        child: CircularProgressIndicator()),
                    error: (_, __) => const SizedBox.shrink(),
                    data: (_) {
                      return ListView.separated(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 20),
                        scrollDirection: Axis.horizontal,
                        itemCount: recentMaterials.length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(width: 14),
                        itemBuilder: (ctx, i) => _MaterialCard(
                          material: recentMaterials[i],
                          onTap: () => context
                              .push('/materials/${recentMaterials[i].id}'),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],

            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        ),
      ),
    );
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }
}

// ── Subwidgets ────────────────────────────────────────────────────────────────

class _ReviewCard extends StatelessWidget {
  final MaterialModel material;
  final VoidCallback onTap;

  const _ReviewCard({required this.material, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                material.isPdf
                    ? Icons.picture_as_pdf_rounded
                    : material.isImage
                        ? Icons.image_rounded
                        : Icons.sticky_note_2_rounded,
                color: AppColors.primary,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(material.title, style: AppTextStyles.labelLarge),
                  const SizedBox(height: 3),
                  Text(
                    material.fileExtension.isEmpty
                        ? 'Ready to study'
                        : '${material.fileExtension.toUpperCase()} • Ready to study',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.textMuted, size: 20),
          ],
        ),
      ),
    );
  }
}

class _MaterialCard extends StatelessWidget {
  final MaterialModel material;
  final VoidCallback onTap;

  const _MaterialCard({required this.material, required this.onTap});

  static const _colors = [
    AppColors.primaryLight,
    AppColors.accent,
    AppColors.info,
    AppColors.success,
    AppColors.warning,
    AppColors.error,
  ];

  Color get _color {
    final index =
        material.id.codeUnits.fold(0, (a, b) => a + b) % _colors.length;
    return _colors[index];
  }

  String _timeAgo() {
    final diff = DateTime.now().difference(material.createdAt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 140,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 90,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.2),
                borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(16)),
              ),
              child: Center(
                child: Icon(
                  material.isPdf
                      ? Icons.picture_as_pdf_rounded
                      : material.isImage
                          ? Icons.image_rounded
                          : Icons.description_rounded,
                  color: color,
                  size: 36,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    material.title,
                    style: AppTextStyles.labelLarge,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _timeAgo(),
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionSkeleton extends StatelessWidget {
  const _SectionSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _SkeletonRow(),
        const SizedBox(height: 10),
        _SkeletonRow(),
      ],
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      height: 72,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
    );
  }
}

class _GetStartedCard extends StatelessWidget {
  final VoidCallback onTap;
  const _GetStartedCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppColors.primary.withValues(alpha: 0.15),
          ),
        ),
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.upload_file_rounded,
                  color: AppColors.primary, size: 32),
            ),
            const SizedBox(height: 16),
            const Text(
              'Upload your first document',
              style: AppTextStyles.headingSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Add a PDF, image, or paste text to generate flashcards, MCQs, and summaries.',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Get Started',
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 15),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptySection extends StatelessWidget {
  final String message;
  final VoidCallback onTap;
  const _EmptySection({required this.message, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.2),
              style: BorderStyle.solid),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_circle_outline_rounded,
                color: AppColors.primary.withValues(alpha: 0.6), size: 20),
            const SizedBox(width: 10),
            Text(message,
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}
