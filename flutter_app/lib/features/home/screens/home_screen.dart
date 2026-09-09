import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shimmer/shimmer.dart';

import '../../../core/router/app_router.dart';
import '../../../core/services/home_widget_bridge.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../auth/providers/auth_provider.dart';
import '../../exam/providers/exam_countdown_provider.dart';
import '../../exam/widgets/readiness_widgets.dart';
import '../../challenge/providers/room_invites_provider.dart';
import '../../challenge/widgets/active_room_card.dart';
import '../../challenge/widgets/join_room_sheet.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';
import '../../practice/providers/study_set_provider.dart';
import '../../practice/widgets/topic_quiz_sheet.dart';
import '../../streak/providers/freeze_provider.dart';
import '../../streak/widgets/freeze_sheet.dart';
import '../../social/providers/social_provider.dart';
import '../providers/home_provider.dart';
import '../../materials/utils/material_visuals.dart';
import '../../../shared/widgets/fade_slide_in.dart';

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
    final materials = materialsAsync.valueOrNull ?? const <MaterialModel>[];
    final readyMaterials = materials.where((m) => m.isReady).toList();
    // A topic quiz creates a material, so plain `materials.isEmpty` would
    // retire the upload CTA the moment someone tries the fast path — exactly
    // the user who still needs to be shown that uploading is the point.
    final hasUploaded = materials.any((m) => !m.isTopic);
    final recentMaterials = materials.take(4).toList();
    final activeRooms = ref.watch(activeRoomsProvider).valueOrNull ?? const [];

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/materials/add'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add_rounded),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () async {
            ref.invalidate(homeStatsProvider);
            ref.invalidate(materialsProvider);
            ref.invalidate(activeRoomsProvider);
            HomeWidgetBridge.syncNow();
            try {
              await Future.wait([
                ref.read(homeStatsProvider.future),
                ref.read(materialsProvider.future),
                ref.read(activeRoomsProvider.future),
              ]);
            } catch (_) {}
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              'assets/images/app-icon-1024.png',
                              width: 32,
                              height: 32,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'ExamSaver',
                            style: AppTextStyles.headingSmall
                                .copyWith(color: AppColors.primary),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.notifications_outlined,
                          color: AppColors.textPrimary,
                        ),
                        onPressed: () {
                          ref.read(socialOpenTabProvider.notifier).state = SocialTabs.inbox;
                          context.go(AppRoutes.social);
                        },
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _HeroCard(
                    firstName: firstName,
                    stats: statsAsync.valueOrNull,
                    greeting: _greeting(),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'Today\'s Mission',
                    style: AppTextStyles.headingMedium,
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: statsAsync.when(
                    loading: () => const _MissionSkeletonCard(),
                    error: (error, _) => _MissionErrorCard(
                      message: error.toString(),
                      onTap: () => ref.invalidate(homeStatsProvider),
                    ),
                    data: (stats) => _MissionCard(
                      mission: stats.mission,
                      streak: stats.streak,
                      studiedToday: stats.studiedToday,
                      onPrimaryTap: () => _openMission(context, stats.mission),
                      onSecondaryTap:
                          _secondaryAction(context, stats.mission.action),
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: statsAsync.when(
                    loading: () => const _StatsRowSkeleton(),
                    error: (_, __) => const SizedBox.shrink(),
                    data: (stats) => _MomentumRow(stats: stats),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 28)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: ref.watch(examCountdownsProvider).when(
                        loading: () => const SizedBox.shrink(),
                        error: (_, __) => const SizedBox.shrink(),
                        data: (exams) => exams.isEmpty
                            // Without this the exam feature is invisible until a
                            // date already exists — which needs the feature to be
                            // discovered first. Gated on owning a material so a
                            // brand-new account isn't nagged about exams it can't
                            // attach to anything yet.
                            ? ((materialsAsync.valueOrNull ?? const []).isEmpty
                                ? const SizedBox.shrink()
                                : Padding(
                                    padding: const EdgeInsets.only(bottom: 28),
                                    child: _SetExamDatePrompt(
                                      onTap: () =>
                                          context.push(AppRoutes.exams),
                                    ),
                                  ))
                            : Padding(
                                padding: const EdgeInsets.only(bottom: 28),
                                child: _ExamCountdownCard(
                                  countdown: exams.first,
                                  // Only the nearest exam gets a card; the rest are
                                  // one tap away rather than pushed off the fold.
                                  otherExamCount: exams.length - 1,
                                  onTap: () => context.push(AppRoutes.exams),
                                ),
                              ),
                      ),
                ),
              ),
              if (activeRooms.isNotEmpty) ...[
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      'Continue where you left off',
                      style: AppTextStyles.headingMedium,
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      children: [
                        for (final room in activeRooms)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: ActiveRoomCard(room: room),
                          ),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 18)),
              ],
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _PlayLiveBanner(
                    onTap: () => context.push(AppRoutes.roomSetup),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Center(
                  child: TextButton.icon(
                    onPressed: () => showJoinRoomSheet(context),
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: const Text('Have a room code? Join a room'),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 28)),
              if (materialsAsync.hasValue && !hasUploaded) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: _GetStartedCard(
                      onTap: () => context.push('/materials/add'),
                    ),
                  ),
                ),
                // Uploading is still the goal — it's what makes the app worth
                // more than a chatbot — but a brand-new user often has no file
                // to hand right now. This is the 15-second path to seeing the
                // app work, and it ends by pointing back at uploading.
                const SliverToBoxAdapter(child: _TopicFastPathCard()),
                const SliverToBoxAdapter(child: SizedBox(height: 28)),
              ],
              // Not an `else`: someone who has only ever typed topics still has
              // materials worth showing here, and still needs the upload card
              // above. Only a user with nothing at all sees neither.
              //
              // The `!hasValue` arm keeps this running while the fetch is in
              // flight, which is what renders the loading skeleton below.
              if (!materialsAsync.hasValue || materials.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Keep Going',
                          style: AppTextStyles.headingMedium,
                        ),
                        TextButton(
                          onPressed: () => context.go(AppRoutes.practice),
                          child: const Text('Open Practice'),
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
                        if (readyMaterials.isEmpty) {
                          return _EmptySection(
                            message: 'Your materials are still processing',
                            onTap: () => context.go(AppRoutes.materials),
                          );
                        }

                        return Column(
                          children: [
                            for (int i = 0;
                                i < readyMaterials.take(2).length;
                                i++) ...[
                              if (i > 0) const SizedBox(height: 10),
                              _ContinueCard(
                                material: readyMaterials[i],
                                onTap: () => context
                                    .push('/materials/${readyMaterials[i].id}'),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 28)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Recent Materials',
                          style: AppTextStyles.headingMedium,
                        ),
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
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (_, __) => const SizedBox.shrink(),
                      data: (_) {
                        return EntranceScope(
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            scrollDirection: Axis.horizontal,
                            itemCount: recentMaterials.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 14),
                            itemBuilder: (ctx, i) => FadeSlideIn.listItem(
                              index: i,
                              child: _MaterialCard(
                                material: recentMaterials[i],
                                onTap: () => context.push(
                                    '/materials/${recentMaterials[i].id}'),
                              ),
                            ),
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
      ),
    );
  }

  static String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  void _openMission(BuildContext context, HomeMission mission) {
    switch (mission.action) {
      case HomeMissionAction.reviewDueCards:
        if (mission.materialId == null) {
          context.go(AppRoutes.practice);
          return;
        }
        final targetId = mission.flashcardSetId ?? mission.materialId!;
        context.push(
          '/practice/flashcards/$targetId',
          extra: GenerateParams(
            materialId: mission.materialId!,
            studySetId: mission.flashcardSetId,
            materialTitle: mission.materialTitle,
            flashcardMode: FlashcardStudyMode.dueOnly,
          ),
        );
        return;
      case HomeMissionAction.studyAllCards:
        if (mission.materialId == null) {
          context.go(AppRoutes.practice);
          return;
        }
        final targetId = mission.flashcardSetId ?? mission.materialId!;
        context.push(
          '/practice/flashcards/$targetId',
          extra: GenerateParams(
            materialId: mission.materialId!,
            studySetId: mission.flashcardSetId,
            materialTitle: mission.materialTitle,
            flashcardMode: FlashcardStudyMode.allCards,
          ),
        );
        return;
      case HomeMissionAction.generateFlashcards:
        if (mission.materialId == null) {
          context.push('/materials/add');
          return;
        }
        context.push(
          '/practice/flashcards/${mission.materialId}',
          extra: GenerateParams(
            materialId: mission.materialId!,
            materialTitle: mission.materialTitle,
          ),
        );
        return;
      case HomeMissionAction.openProcessingMaterial:
        if (mission.materialId == null) {
          context.go(AppRoutes.materials);
          return;
        }
        context.push('/materials/${mission.materialId}');
        return;
      case HomeMissionAction.uploadMaterial:
        context.push('/materials/add');
        return;
    }
  }

  VoidCallback? _secondaryAction(
    BuildContext context,
    HomeMissionAction action,
  ) {
    switch (action) {
      case HomeMissionAction.reviewDueCards:
      case HomeMissionAction.studyAllCards:
        return () => context.go(AppRoutes.practice);
      case HomeMissionAction.generateFlashcards:
      case HomeMissionAction.openProcessingMaterial:
        return () => context.go(AppRoutes.materials);
      case HomeMissionAction.uploadMaterial:
        return null;
    }
  }
}

class _HeroCard extends ConsumerWidget {
  final String firstName;
  final HomeStats? stats;
  final String greeting;

  const _HeroCard({
    required this.firstName,
    required this.stats,
    required this.greeting,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final streakLabel = stats == null
        ? 'Loading your mission...'
        : stats!.streak == 0
            ? 'Start your streak'
            : '${stats!.streak} day streak';

    final badgeColor =
        stats?.studiedToday == true ? AppColors.accent : AppColors.streakFire;

    final freezeAsync = ref.watch(freezeStateProvider);
    final freeze = freezeAsync.valueOrNull;

    return Container(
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
            '$greeting,\n$firstName!',
            style: AppTextStyles.displayMedium.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            stats?.heroSubtitle ??
                'Pulling together today\'s best study move...',
            style: AppTextStyles.bodyMedium.copyWith(color: Colors.white70),
          ),
          const SizedBox(height: 16),
          // Streak pill + freeze shield pill
          Row(
            children: [
              // Streak pill
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      stats?.studiedToday == true
                          ? Icons.check_circle_rounded
                          : Icons.local_fire_department_rounded,
                      color: badgeColor,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      streakLabel,
                      style: AppTextStyles.labelLarge
                          .copyWith(color: Colors.white),
                    ),
                  ],
                ),
              ),

              // Freeze shield pill — only shown for paid users
              if (freeze != null && !freeze.isLocked) ...[
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: () => showFreezeSheet(
                    context: context,
                    ref: ref,
                    streak: stats?.streak ?? 0,
                    studiedToday: stats?.studiedToday ?? false,
                  ),
                  child: _FreezePill(freeze: freeze),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// ── Freeze pill shown in the hero card ────────────────────────────────────────

class _FreezePill extends StatelessWidget {
  final FreezeState freeze;

  const _FreezePill({required this.freeze});

  @override
  Widget build(BuildContext context) {
    final Color color;
    final String label;
    final IconData icon;

    if (freeze.isFrozen) {
      color = AppColors.info;
      label = 'Protected';
      icon = Icons.shield_rounded;
    } else if (freeze.isUnlimited) {
      color = Colors.white;
      label = '∞';
      icon = Icons.all_inclusive_rounded;
    } else if (freeze.hasFreeze) {
      color = Colors.white;
      label = '×${freeze.freezesRemaining}';
      icon = Icons.shield_rounded;
    } else {
      color = Colors.white54;
      label = '0';
      icon = Icons.shield_outlined;
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: freeze.isFrozen
            ? AppColors.info.withValues(alpha: 0.3)
            : Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(24),
        border: freeze.isFrozen
            ? Border.all(color: AppColors.info.withValues(alpha: 0.5))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 16),
          const SizedBox(width: 5),
          Text(
            label,
            style: AppTextStyles.labelMedium.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _MissionCard extends StatelessWidget {
  final HomeMission mission;
  final int streak;
  final bool studiedToday;
  final VoidCallback onPrimaryTap;
  final VoidCallback? onSecondaryTap;

  const _MissionCard({
    required this.mission,
    required this.streak,
    required this.studiedToday,
    required this.onPrimaryTap,
    required this.onSecondaryTap,
  });

  @override
  Widget build(BuildContext context) {
    final statusText = studiedToday
        ? 'Study logged today'
        : streak > 0
            ? 'Streak protection active'
            : 'Build day one';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: AppColors.accentGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'ONE CLEAR NEXT STEP',
                      style: AppTextStyles.overline,
                    ),
                    Text(mission.title, style: AppTextStyles.headingSmall),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            mission.subtitle,
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _MissionPill(
                icon: Icons.schedule_rounded,
                label:
                    '${mission.estimatedMinutes} min ${mission.estimatedMinutes == 1 ? 'session' : 'session'}',
              ),
              _MissionPill(
                icon: Icons.local_fire_department_rounded,
                label: statusText,
              ),
              if (mission.materialTitle != null)
                _MissionPill(
                  icon: Icons.menu_book_rounded,
                  label: mission.materialTitle!,
                ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onPrimaryTap,
              icon: const Icon(Icons.play_arrow_rounded, color: Colors.white),
              label: Text(
                mission.ctaLabel,
                style: AppTextStyles.buttonText.copyWith(color: Colors.white),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
          if (onSecondaryTap != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onSecondaryTap,
                child: Text(
                  mission.action == HomeMissionAction.generateFlashcards ||
                          mission.action ==
                              HomeMissionAction.openProcessingMaterial
                      ? 'See materials'
                      : 'Open practice',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MissionPill extends StatelessWidget {
  final IconData icon;
  final String label;

  const _MissionPill({
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppColors.primary),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  AppTextStyles.labelMedium.copyWith(color: AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }
}

class _MomentumRow extends StatelessWidget {
  final HomeStats stats;

  const _MomentumRow({required this.stats});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _MomentumTile(
            label: 'Due Now',
            value: stats.dueReviews == 0 ? '0' : '${stats.dueReviews}',
            hint: stats.dueReviews == 0 ? 'caught up' : 'cards',
            color: AppColors.primary,
            icon: Icons.alarm_rounded,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _MomentumTile(
            label: 'Streak',
            value: '${stats.streak}',
            hint: stats.streak == 1 ? 'day' : 'days',
            color: AppColors.streakFire,
            icon: Icons.local_fire_department_rounded,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _MomentumTile(
            label: 'Ready',
            value: '${stats.readyMaterials}',
            hint: stats.readyMaterials == 1 ? 'material' : 'materials',
            color: AppColors.info,
            icon: Icons.menu_book_rounded,
          ),
        ),
      ],
    );
  }
}

class _MomentumTile extends StatelessWidget {
  final String label;
  final String value;
  final String hint;
  final Color color;
  final IconData icon;

  const _MomentumTile({
    required this.label,
    required this.value,
    required this.hint,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 10),
          Text(
            label,
            style:
                AppTextStyles.caption.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: AppTextStyles.headingSmall.copyWith(color: color),
          ),
          Text(
            hint,
            style: AppTextStyles.caption,
          ),
        ],
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  final MaterialModel material;
  final VoidCallback onTap;

  const _ContinueCard({
    required this.material,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _MaterialCard extends StatelessWidget {
  final MaterialModel material;
  final VoidCallback onTap;

  const _MaterialCard({
    required this.material,
    required this.onTap,
  });

  String _timeAgo() {
    final diff = DateTime.now().difference(material.createdAt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final color = materialAccentColor(material);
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
            // Only this list is tagged, never the "Keep Going" cards above:
            // a ready+recent material sits in both at once, and two live heroes
            // sharing a tag is a crash, not a degraded animation.
            Hero(
              tag: materialHeroTag(material),
              child: Container(
                height: 90,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.2),
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: Center(
                  child: Icon(materialIcon(material), color: color, size: 36),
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

class _MissionSkeletonCard extends StatelessWidget {
  const _MissionSkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surfaceVariant,
      highlightColor: Colors.white,
      child: Container(
        height: 220,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }
}

class _MissionErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onTap;

  const _MissionErrorCard({
    required this.message,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'We couldn\'t load today\'s mission',
            style: AppTextStyles.headingSmall,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: onTap,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _StatsRowSkeleton extends StatelessWidget {
  const _StatsRowSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surfaceVariant,
      highlightColor: Colors.white,
      child: const Row(
        children: [
          Expanded(child: _SkeletonTile()),
          SizedBox(width: 12),
          Expanded(child: _SkeletonTile()),
          SizedBox(width: 12),
          Expanded(child: _SkeletonTile()),
        ],
      ),
    );
  }
}

class _SkeletonTile extends StatelessWidget {
  const _SkeletonTile();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 110,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
    );
  }
}

class _SectionSkeleton extends StatelessWidget {
  const _SectionSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surfaceVariant,
      highlightColor: Colors.white,
      child: const Column(
        children: [
          _SkeletonRow(),
          SizedBox(height: 10),
          _SkeletonRow(),
        ],
      ),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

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

class _TopicFastPathCard extends StatelessWidget {
  const _TopicFastPathCard();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(child: Divider(color: AppColors.border)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'or',
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.textMuted),
                ),
              ),
              const Expanded(child: Divider(color: AppColors.border)),
            ],
          ),
          const SizedBox(height: 16),
          Material(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => showTopicQuizSheet(context),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.bolt_rounded,
                          color: AppColors.primary, size: 22),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('No file to hand?',
                              style: AppTextStyles.labelLarge),
                          const SizedBox(height: 2),
                          Text(
                            'Type a topic and start quizzing in seconds.',
                            style: AppTextStyles.bodySmall
                                .copyWith(color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        color: AppColors.textMuted),
                  ],
                ),
              ),
            ),
          ),
        ],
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
              child: const Icon(
                Icons.upload_file_rounded,
                color: AppColors.primary,
                size: 32,
              ),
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
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Get Started',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExamCountdownCard extends StatelessWidget {
  final ExamCountdown countdown;
  final int otherExamCount;
  final VoidCallback onTap;

  const _ExamCountdownCard({
    required this.countdown,
    required this.otherExamCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Urgency colours the frame (how soon), readiness colours the ring (how
    // prepared) — two independent facts that must not be conflated.
    final Color accentColor;
    if (countdown.isToday || countdown.isUrgent) {
      accentColor = AppColors.error;
    } else if (countdown.isSoon) {
      accentColor = AppColors.warning;
    } else {
      accentColor = AppColors.info;
    }

    final readiness = countdown.readiness;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: accentColor.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ReadinessRing(readiness: readiness, size: 72),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('UPCOMING EXAM',
                          style: AppTextStyles.overline),
                      const SizedBox(height: 2),
                      Text(
                        countdown.material.title,
                        style: AppTextStyles.headingSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(Icons.event_rounded,
                              size: 13, color: accentColor),
                          const SizedBox(width: 4),
                          Text(
                            countdown.isToday
                                ? 'Exam today — good luck!'
                                : countdown.daysLeft == 1
                                    ? '1 day left'
                                    : '${countdown.daysLeft} days left',
                            style: AppTextStyles.labelSmall
                                .copyWith(color: accentColor),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: accentColor.withValues(alpha: 0.6),
                  size: 20,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              countdown.nextAction,
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
            if (otherExamCount > 0) ...[
              const SizedBox(height: 8),
              Text(
                '+$otherExamCount more exam${otherExamCount == 1 ? '' : 's'} coming up',
                style:
                    AppTextStyles.caption.copyWith(color: AppColors.textMuted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SetExamDatePrompt extends StatelessWidget {
  final VoidCallback onTap;
  const _SetExamDatePrompt({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.info.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.event_available_rounded,
                  size: 18, color: AppColors.info),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Got an exam coming up?',
                      style: AppTextStyles.labelMedium),
                  const SizedBox(height: 2),
                  Text(
                    'Set the date and track how ready you are',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 20, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}

class _PlayLiveBanner extends StatelessWidget {
  final VoidCallback onTap;

  const _PlayLiveBanner({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              AppColors.accent,
              AppColors.accent.withValues(alpha: 0.75),
            ],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: AppColors.accent.withValues(alpha: 0.3),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.person_add_rounded,
                color: Colors.white,
                size: 24,
              ),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Challenge a Friend to a Quiz',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Invite a friend and compete in a live quiz',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white70,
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

  const _EmptySection({
    required this.message,
    required this.onTap,
  });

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
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.add_circle_outline_rounded,
              color: AppColors.primary.withValues(alpha: 0.6),
              size: 20,
            ),
            const SizedBox(width: 10),
            Text(
              message,
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
