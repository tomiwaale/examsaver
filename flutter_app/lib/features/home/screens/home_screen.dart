import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shimmer/shimmer.dart';

import '../../../core/router/app_router.dart';
import '../../../core/services/home_widget_bridge.dart';
import '../../../core/theme/app_colors.dart';
import '../widgets/create_options_sheet.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../auth/providers/auth_provider.dart';
import '../../exam/providers/exam_countdown_provider.dart';
import '../../exam/widgets/readiness_widgets.dart';
import '../../campaign/widgets/campaign_prompt.dart';
import '../../challenge/providers/challenge_provider.dart';
import '../../challenge/providers/room_invites_provider.dart';
import '../../challenge/widgets/active_challenge_card.dart';
import '../../challenge/widgets/active_room_card.dart';
import '../../materials/models/material_model.dart';
import '../../messages/providers/messages_provider.dart';
import '../../notifications/providers/notifications_provider.dart';
import '../../materials/providers/materials_provider.dart';
import '../../practice/providers/study_set_provider.dart';
import '../../practice/widgets/topic_quiz_sheet.dart';
import '../../streak/providers/freeze_provider.dart';
import '../../streak/widgets/freeze_sheet.dart';
import '../../streak/providers/restore_provider.dart';
import '../../streak/widgets/restore_sheet.dart';
import '../../profile/providers/profile_provider.dart';
import '../../profile/widgets/profile_ui.dart';
import '../providers/home_provider.dart';
import '../../materials/utils/material_visuals.dart';
import '../../../shared/widgets/fade_slide_in.dart';
import '../../../shared/widgets/icon_3d.dart';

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
    // One rail now stands in for the old "Keep Going" list and "Recent
    // Materials" row, which showed the same material twice whenever it was
    // both ready and recent. Ready first: those are the ones studiable now.
    final railMaterials = [
      ...readyMaterials,
      ...materials.where((m) => !m.isReady),
    ].take(6).toList();
    final activeRooms = ref.watch(activeRoomsProvider).valueOrNull ?? const [];
    final activeChallenges =
        ref.watch(activeChallengesProvider).valueOrNull ?? const [];

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        // Two ways to start something worth studying from now — record it, or
        // bring a file — so the button asks instead of assuming.
        onPressed: () => showCreateOptionsSheet(context),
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
            ref.invalidate(activeChallengesProvider);
            // The bell lives on this screen, so a pull here is the user's way
            // to recover its count if the realtime channel missed an event.
            ref.invalidate(unreadMessageCountProvider);
            ref.invalidate(currentAvatarUrlProvider);
            HomeWidgetBridge.syncNow();
            try {
              await Future.wait([
                ref.read(homeStatsProvider.future),
                ref.read(materialsProvider.future),
                ref.read(activeRoomsProvider.future),
                ref.read(activeChallengesProvider.future),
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
                      const _NotificationBell(),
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
                    avatarUrl: ref.watch(currentAvatarUrlProvider).valueOrNull,
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: statsAsync.when(
                    // The cached read lands first and the fresh one a moment
                    // later. Only the very first load has nothing to show, so
                    // only the very first load gets a skeleton.
                    skipLoadingOnReload: true,
                    skipLoadingOnRefresh: true,
                    loading: () => const _MissionSkeleton(),
                    error: (error, _) => _MissionErrorCard(
                      message: friendlyError(
                        error,
                        context: 'home-mission',
                        action: 'load today\'s next step',
                      ),
                      onTap: () => ref.invalidate(homeStatsProvider),
                    ),
                    data: (stats) => _MissionBlock(
                      mission: stats.mission,
                      onTap: () => _openMission(context, stats.mission),
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: statsAsync.when(
                    skipLoadingOnReload: true,
                    skipLoadingOnRefresh: true,
                    loading: () => const _MomentumSkeleton(),
                    error: (_, __) => const SizedBox.shrink(),
                    data: (stats) => _MomentumStrip(stats: stats),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 22)),

              // The weekly draw. Draws nothing — it opens a sheet, and only on
              // the opens where the user's standing in the draw has actually
              // changed. It used to be a permanent card in this slot, which
              // meant Home carried a prize pitch on every single visit whether
              // or not anything about it had moved.
              const SliverToBoxAdapter(child: CampaignDrawPrompt()),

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
                                    padding: const EdgeInsets.only(bottom: 22),
                                    child: _SetExamDatePrompt(
                                      onTap: () =>
                                          context.push(AppRoutes.exams),
                                    ),
                                  ))
                            : Padding(
                                padding: const EdgeInsets.only(bottom: 22),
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
              // Rooms and 1-on-1 challenges share one section: both are things
              // already in flight that the user can only reach again from here.
              if (activeRooms.isNotEmpty || activeChallenges.isNotEmpty) ...[
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: _SectionHeading('Continue where you left off'),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 10)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      children: [
                        // Challenges first: a live match is on a timer that is
                        // already running, so it is the more urgent of the two.
                        for (final challenge in activeChallenges)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: ActiveChallengeCard(challenge: challenge),
                          ),
                        for (final room in activeRooms)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: ActiveRoomCard(room: room),
                          ),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
              ],
              // One row where a gradient banner and a "have a room code?" text
              // button used to sit apart. Both landed on the same screen, and
              // that screen already offers joining by code — so the second
              // entry point was only ever competing with the first.
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _StudyWithFriendsRow(
                    onTap: () => context.push(AppRoutes.roomSetup),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 22)),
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
                const SliverToBoxAdapter(child: SizedBox(height: 22)),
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
                    padding: const EdgeInsets.only(left: 20, right: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const _SectionHeading('Continue studying'),
                        TextButton(
                          onPressed: () => context.go(AppRoutes.materials),
                          child: const Text('See all'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 4)),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 124,
                    child: materialsAsync.when(
                      skipLoadingOnReload: true,
                      skipLoadingOnRefresh: true,
                      loading: () => const _RailSkeleton(),
                      error: (_, __) => const SizedBox.shrink(),
                      data: (_) => EntranceScope(
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          itemCount: railMaterials.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 10),
                          itemBuilder: (ctx, i) => FadeSlideIn.listItem(
                            index: i,
                            child: _StudyCard(
                              material: railMaterials[i],
                              onTap: () => context
                                  .push('/materials/${railMaterials[i].id}'),
                            ),
                          ),
                        ),
                      ),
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
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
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
}

/// The inbox entry point. It carries the same count as the Social tab in the
/// bottom bar, because a bell that never changes reads as a dead control
/// whether or not it navigates.
class _NotificationBell extends ConsumerWidget {
  const _NotificationBell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(notificationBadgeCountProvider);

    final button = IconButton(
      icon: const Icon(
        Icons.notifications_outlined,
        color: AppColors.textPrimary,
      ),
      tooltip: 'Notifications',
      // The feed itself, not a shortcut to one of the places things land. No
      // global state is written on the way: an earlier version set a provider
      // on the line before this one, so anything that threw there took the
      // navigation down with it silently.
      onPressed: () => context.push(AppRoutes.notifications),
    );

    if (count == 0) return button;

    return Badge.count(
      count: count,
      alignment: const Alignment(0.35, -0.45),
      child: button,
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String text;

  const _SectionHeading(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTextStyles.headingSmall.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  final String firstName;
  final HomeStats? stats;
  final String greeting;

  /// Null while the profile row is still loading, or for an account that has
  /// no avatar yet — [ProfileAvatar] falls back to the initial either way.
  final String? avatarUrl;

  const _HeroCard({
    required this.firstName,
    required this.stats,
    required this.greeting,
    required this.avatarUrl,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$greeting, $firstName',
                  style: AppTextStyles.headingSmall.copyWith(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  stats?.heroSubtitle ??
                      'Pulling together today\'s best study move...',
                  style: AppTextStyles.bodySmall.copyWith(
                    fontSize: 13,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          // The face the user picked, on the one surface they open every
          // day. Tapping it is the shortcut to the profile that owns it.
          GestureDetector(
            onTap: () => context.go(AppRoutes.profile),
            behavior: HitTestBehavior.opaque,
            child: ProfileAvatar(
              name: firstName,
              url: avatarUrl,
              radius: 22,
              // Without the ring a light avatar dissolves into the indigo.
              ringColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

/// The day's single instruction: no card, no pills, no second link — the whole
/// point is that there is one thing to do and one button that does it.
class _MissionBlock extends StatelessWidget {
  final HomeMission mission;
  final VoidCallback onTap;

  const _MissionBlock({required this.mission, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'One clear next step',
          style: AppTextStyles.bodySmall.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 5),
        Text(
          mission.title,
          style: AppTextStyles.headingSmall.copyWith(
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          mission.metaParts.join(' · '),
          style: AppTextStyles.bodySmall.copyWith(
            fontSize: 13,
            color: AppColors.textSecondary,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton.icon(
            onPressed: onTap,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(mission.ctaLabel),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: AppTextStyles.buttonTextSmall.copyWith(fontSize: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MomentumStrip extends ConsumerWidget {
  final HomeStats stats;

  const _MomentumStrip({required this.stats});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final freeze = ref.watch(freezeStateProvider).valueOrNull;
    // Freezes are a paid feature; for everyone else the streak segment is just
    // a number, with nothing to tap.
    final showFreeze = freeze != null && !freeze.isLocked;

    // A recoverable broken streak outranks the freeze: a shield means nothing
    // to someone staring at a zero. Free users see the offer too — that is the
    // one moment the upgrade actually means something to them.
    final restore = ref.watch(restoreStateProvider).valueOrNull;
    final showRestore = restore != null && restore.hasOffer;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _MomentumSegment(
                icon: Icons.alarm_rounded,
                color: AppColors.primary,
                value: '${stats.dueReviews}',
                label: 'Due now',
              ),
            ),
            const VerticalDivider(
                width: 1, thickness: 1, color: AppColors.border),
            Expanded(
              // The only streak left on the screen now that the hero pill is
              // gone, so it also has to be the way into the freeze sheet.
              child: _MomentumSegment(
                icon: stats.studiedToday
                    ? Icons.check_circle_rounded
                    : Icons.local_fire_department_rounded,
                color: AppColors.streakFire,
                value: '${stats.streak}',
                label: 'Day streak',
                badge: showRestore
                    ? _RestoreChip(restore: restore)
                    : showFreeze
                        ? _FreezeChip(freeze: freeze)
                        : null,
                onTap: showRestore
                    ? () => _openRestore(context, ref, stats)
                    : showFreeze
                        ? () => showFreezeSheet(
                              context: context,
                              ref: ref,
                              streak: stats.streak,
                              studiedToday: stats.studiedToday,
                            )
                        : null,
              ),
            ),
            const VerticalDivider(
                width: 1, thickness: 1, color: AppColors.border),
            Expanded(
              child: _MomentumSegment(
                icon: Icons.menu_book_rounded,
                color: AppColors.info,
                value: '${stats.readyMaterials}',
                label: 'Ready',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the restore sheet and honours the exit it hands back: the sheet can
/// send the user to the cheaper freeze, or straight into a session when the
/// restored streak still needs today's study to survive the night.
Future<void> _openRestore(
  BuildContext context,
  WidgetRef ref,
  HomeStats stats,
) async {
  final exit = await showRestoreSheet(context: context, ref: ref);
  if (!context.mounted) return;

  switch (exit) {
    case RestoreSheetExit.useFreeze:
      await showFreezeSheet(
        context: context,
        ref: ref,
        streak: stats.streak,
        studiedToday: stats.studiedToday,
      );
    case RestoreSheetExit.studyNow:
      context.go(AppRoutes.practice);
    case null:
      break;
  }
}

class _MomentumSegment extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String value;
  final String label;

  /// Extra chip under the label. Only the streak segment uses it, and the
  /// segments stretch to a shared height so one badge doesn't skew the row.
  final Widget? badge;

  final VoidCallback? onTap;

  const _MomentumSegment({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
    this.badge,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(height: 6),
            Text(
              value,
              style: AppTextStyles.headingSmall.copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: AppTextStyles.caption
                  .copyWith(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
            if (badge != null) ...[
              const SizedBox(height: 6),
              badge!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Streak protection, shown inside the streak segment rather than beside it —
/// a shield is only meaningful next to the thing it is shielding.
class _FreezeChip extends StatelessWidget {
  final FreezeState freeze;

  const _FreezeChip({required this.freeze});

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
      color = AppColors.textSecondary;
      label = '∞';
      icon = Icons.all_inclusive_rounded;
    } else if (freeze.hasFreeze) {
      color = AppColors.textSecondary;
      label = '×${freeze.freezesRemaining}';
      icon = Icons.shield_rounded;
    } else {
      color = AppColors.textMuted;
      label = '0';
      icon = Icons.shield_outlined;
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: freeze.isFrozen
            ? AppColors.info.withValues(alpha: 0.12)
            : AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption.copyWith(fontSize: 10, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sits where the freeze chip normally sits, because it answers the same
/// question — "what can I do about this streak?" — with a different answer.
class _RestoreChip extends StatelessWidget {
  final RestoreState restore;

  const _RestoreChip({required this.restore});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.streakFire.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.restore_rounded,
              size: 11, color: AppColors.streakFire),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              'Restore ${restore.lostStreak}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption
                  .copyWith(fontSize: 10, color: AppColors.streakFire),
            ),
          ),
        ],
      ),
    );
  }
}

class _StudyCard extends StatelessWidget {
  final MaterialModel material;
  final VoidCallback onTap;

  const _StudyCard({
    required this.material,
    required this.onTap,
  });

  String get _status {
    if (material.isReady) return 'Ready to study';
    if (material.isProcessing) return 'Still processing';
    return 'Tap to check';
  }

  @override
  Widget build(BuildContext context) {
    final color = materialAccentColor(material);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 134,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Safe to tag now that the two material sections are one list: a
            // material that was both ready and recent used to appear in both
            // at once, and two live heroes sharing a tag throws.
            Hero(
              tag: materialHeroTag(material),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(materialIcon(material), color: color, size: 17),
              ),
            ),
            const SizedBox(height: 10),
            // Flexible, not a plain Text: the rail's height is fixed, so a
            // two-line title at a large text scale would otherwise overflow
            // the card rather than losing a line to the ellipsis.
            Flexible(
              child: Text(
                material.title,
                style: AppTextStyles.labelLarge.copyWith(fontSize: 13),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _status,
              style:
                  AppTextStyles.caption.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _MissionSkeleton extends StatelessWidget {
  const _MissionSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surfaceVariant,
      highlightColor: Colors.white,
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SkeletonBar(width: 110, height: 12),
          SizedBox(height: 10),
          _SkeletonBar(width: 210, height: 18),
          SizedBox(height: 10),
          _SkeletonBar(width: 160, height: 13),
          SizedBox(height: 16),
          _SkeletonBar(height: 46, radius: 14),
        ],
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'We couldn\'t load today\'s next step',
            style: AppTextStyles.headingSmall.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;

  const _SkeletonBar({this.width, required this.height, this.radius = 8});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width ?? double.infinity,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

class _MomentumSkeleton extends StatelessWidget {
  const _MomentumSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surfaceVariant,
      highlightColor: Colors.white,
      child: const _SkeletonBar(height: 96, radius: 16),
    );
  }
}

class _RailSkeleton extends StatelessWidget {
  const _RailSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.surfaceVariant,
      highlightColor: Colors.white,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 3,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, __) => Container(
          width: 134,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
          ),
        ),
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
          _QuietRow(
            icon: Icons.bolt_rounded,
            color: AppColors.primary,
            title: 'No file to hand?',
            subtitle: 'Type a topic and start quizzing in seconds',
            onTap: () => showTopicQuizSheet(context),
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
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            // The tinted circle was chrome the flat glyph needed to feel
            // placed; the model carries its own weight and looks boxed in
            // with it. Same call as the practice screen's empty state.
            //
            // This is the only Icon3D on the home screen, which is what
            // licenses the float: instances share no phase offset, so a
            // second one in view would bob in lockstep and read as a glitch.
            const Icon3D('file-text', size: 88),
            const SizedBox(height: 12),
            Text(
              'Upload your first document',
              style: AppTextStyles.headingSmall.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Add a PDF, image, or paste text to generate flashcards, MCQs, and summaries.',
              style: AppTextStyles.bodySmall.copyWith(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                onPressed: onTap,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  textStyle:
                      AppTextStyles.buttonTextSmall.copyWith(fontSize: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text('Get started'),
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
    // A far-off exam gets the plain border every other card has; the tint is
    // reserved for the dates that actually warrant attention today.
    final pressing =
        countdown.isToday || countdown.isUrgent || countdown.isSoon;

    final eyebrow = countdown.isToday
        ? 'Exam today — good luck!'
        : countdown.daysLeft == 1
            ? 'Upcoming exam · 1 day left'
            : 'Upcoming exam · ${countdown.daysLeft} days left';

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color:
                pressing ? accentColor.withValues(alpha: 0.3) : AppColors.border,
          ),
        ),
        child: Row(
          children: [
            ReadinessRing(readiness: countdown.readiness, size: 54),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    eyebrow,
                    style: AppTextStyles.caption.copyWith(
                      color: pressing ? accentColor : AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    countdown.material.title,
                    style: AppTextStyles.labelLarge.copyWith(fontSize: 14),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    countdown.nextAction,
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (otherExamCount > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '+$otherExamCount more exam${otherExamCount == 1 ? '' : 's'} coming up',
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textMuted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}

/// The row shape the secondary entry points share: a tinted icon tile, a
/// title, a line of explanation, a chevron. Each one is one tap to one place,
/// so none of them competes with the mission button above.
class _QuietRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _QuietRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    return Material(
      color: AppColors.surface,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: AppColors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 18, color: color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTextStyles.labelLarge.copyWith(fontSize: 13),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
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
    return _QuietRow(
      icon: Icons.event_available_rounded,
      color: AppColors.info,
      title: 'Got an exam coming up?',
      subtitle: 'Set the date and track how ready you are',
      onTap: onTap,
    );
  }
}

/// Replaces a gradient "Challenge a Friend" banner and a separate "have a room
/// code?" text button. The screen it opens offers both, so splitting them here
/// only made the quieter one look like the lesser option.
class _StudyWithFriendsRow extends StatelessWidget {
  final VoidCallback onTap;

  const _StudyWithFriendsRow({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _QuietRow(
      icon: Icons.people_alt_rounded,
      color: AppColors.primary,
      title: 'Study with friends',
      subtitle: 'Challenge someone or join with a room code',
      onTap: onTap,
    );
  }
}
