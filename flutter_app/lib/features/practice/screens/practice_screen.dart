import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/icon_3d.dart';
import '../models/saved_quiz.dart';
import '../providers/saved_quizzes_provider.dart';
import '../widgets/saved_quiz_card.dart';
import '../providers/study_set_provider.dart';
import '../widgets/explain_sheet.dart';
import '../widgets/topic_quiz_sheet.dart';
import '../../case_scenario/providers/case_provider.dart';

class PracticeScreen extends ConsumerWidget {
  const PracticeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dueCount = ref.watch(dueReviewsCountProvider).valueOrNull ?? 0;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // Header
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Text('Practice', style: AppTextStyles.headingLarge),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),

            // The fastest path to a first quiz, and where a user lands when
            // their notes don't cover something. It stays the hero even for
            // someone with a full library, because it is the only action on
            // the screen that needs nothing uploaded first.
            const SliverToBoxAdapter(child: _QuickQuizHero()),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),

            // The three quieter doorways, at equal weight because none of them
            // is a next step — they are all places to go and look something
            // up. As stacked full-width cards they read as a queue of things
            // to do, which is what made the top of this screen feel busy.
            const SliverToBoxAdapter(child: _DoorwayRow()),

            if (dueCount > 0) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
              SliverToBoxAdapter(child: _DueTodayCard(count: dueCount)),
            ],

            // Clinical cases. A full-width card rather than a fourth doorway
            // tile: it is a sustained thing to DO, not somewhere to look
            // something up, and the row above is deliberately only look-ups.
            // Renders nothing when the library is empty, which it is until a
            // doctor has signed a case off.
            //
            // Hidden for now, in every build. Not mounting the card at all also
            // skips the catalogue fetch it would make. Turn it back on for a
            // dev run with --dart-define=CLINICAL_CASES=true.
            if (_clinicalCasesEnabled)
              const SliverToBoxAdapter(child: _ClinicalCasesCard()),

            // Quizzes worth returning to — a paused attempt above all. Renders
            // nothing until the user has actually started one.
            const SliverToBoxAdapter(child: _JumpBackIn()),

            // The library lives on its own tab. This is a pointer to it, not a
            // second copy of it: listing materials here is what made Practice,
            // Materials and the Home rail all answer the same question.
            const SliverToBoxAdapter(child: SizedBox(height: 28)),
            const SliverToBoxAdapter(child: _AllMaterialsRow()),

            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        ),
      ),
    );
  }
}

// ── Top-of-screen entries ────────────────────────────────────────────────────

/// Type a topic, get a quiz. Sits above the material list because a new user
/// has no materials yet, and uploading one takes minutes — this takes seconds.
class _QuickQuizHero extends StatelessWidget {
  const _QuickQuizHero();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => showTopicQuizSheet(context),
          child: Ink(
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  // The only animated icon on the screen. Icon3D instances
                  // share no phase offset, so a second one in view would bob
                  // in lockstep with this and read as a glitch rather than
                  // as drift — the doorway tiles below therefore hold still.
                  //
                  // 'flash-light' rather than 'flash': the icons are tinted at
                  // build time, and the indigo tint used everywhere else would
                  // sink into this gradient.
                  const Icon3D('flash-light', size: 60),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Quick Quiz',
                          style: AppTextStyles.headingSmall
                              .copyWith(color: Colors.white),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Type any topic — no upload needed',
                          style: AppTextStyles.bodySmall
                              .copyWith(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded,
                      color: Colors.white70),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Explain / Quizzes / Answers, three ways into things the user already has.
class _DoorwayRow extends ConsumerWidget {
  const _DoorwayRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quizCount = ref.watch(savedQuizzesProvider).valueOrNull?.length ?? 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DoorwayTile(
              icon: 'bulb',
              label: 'Explain',
              caption: 'Ask anything',
              onTap: () => showExplainSheet(context),
            ),
            const SizedBox(width: 10),
            _DoorwayTile(
              icon: 'bookmark',
              label: 'Quizzes',
              caption: quizCount == 0 ? 'None yet' : '$quizCount saved',
              onTap: () => context.push(AppRoutes.savedQuizzes),
            ),
            const SizedBox(width: 10),
            // Saved explanations used to be reachable only from an icon button
            // tucked into the Explain row, plus a long-press on that row — and
            // this screen is its only entry point in the whole app. A tile of
            // its own is the least it needs to be findable.
            _DoorwayTile(
              icon: 'file-text',
              label: 'Answers',
              caption: 'Saved replies',
              onTap: () => context.push(AppRoutes.savedExplanations),
            ),
          ],
        ),
      ),
    );
  }
}

class _DoorwayTile extends StatelessWidget {
  final String icon;
  final String label;
  final String caption;
  final VoidCallback onTap;

  const _DoorwayTile({
    required this.icon,
    required this.label,
    required this.caption,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // 52 is close to the floor for these models — much smaller and
                // the modelling turns to mush — but a tile this size cannot
                // carry the 64px+ that Icon3D is really drawn for.
                Icon3D(icon, size: 52, animate: false),
                const SizedBox(height: 8),
                Text(
                  label,
                  style: AppTextStyles.labelMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  caption,
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether the Practice screen shows the "Clerk a patient" doorway. Off unless
/// the build passes --dart-define=CLINICAL_CASES=true.
const _clinicalCasesEnabled = bool.fromEnvironment('CLINICAL_CASES');

/// How many cards are waiting, across every material — and the way in.
/// Entry point for clinical case scenarios.
///
/// Hidden from students while the library is empty. The publish gate refuses
/// unreviewed cases, so an empty library is the normal state before sign-off —
/// and a card that leads to "nothing here yet" teaches a student to stop
/// tapping it.
///
/// Debug builds always render it, because the same rule made the whole feature
/// invisible to the people building it: both seed cases are fixtures, fixtures
/// are excluded from the catalogue, and an empty catalogue collapsed the only
/// doorway. The subtitle then carries the real state — loading, failed, or
/// empty — so a missing library is legible instead of silent.
///
/// Failure is the case worth naming. `maybeWhen(orElse: 0)` treated a 404 or a
/// dropped connection exactly like a signed-off-nothing library, so a broken
/// backend and a working one looked identical from this screen.
class _ClinicalCasesCard extends ConsumerWidget {
  const _ClinicalCasesCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cases = ref.watch(caseLibraryProvider);
    final count = cases.maybeWhen(data: (c) => c.length, orElse: () => 0);

    // Students see a doorway only when there is something behind it.
    if (count == 0 && !kDebugMode) return const SizedBox.shrink();

    final subtitle = cases.when(
      data: (c) => c.isEmpty
          ? 'No cases published yet · debug build'
          : c.length == 1
              ? '1 case · take the history, then face the consultant'
              : '${c.length} cases · take the history, then face the consultant',
      loading: () => 'Loading the library…',
      error: (e, _) => 'Library unavailable · $e',
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => context.push(AppRoutes.caseLibrary),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.medical_services_rounded,
                      color: AppColors.primary, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Clerk a patient',
                          style: AppTextStyles.headingSmall),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DueTodayCard extends StatelessWidget {
  final int count;
  const _DueTodayCard({required this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => context.push(AppRoutes.reviewDue),
          child: Ink(
            decoration: BoxDecoration(
              gradient: AppColors.accentGradient,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                children: [
                  const Icon3D('clock', size: 56, animate: false),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$count ${count == 1 ? 'card' : 'cards'} due today',
                          // Ink on mint. The white this used to use sits at
                          // about 1.6:1 against #00E5CC — under WCAG's 4.5:1
                          // floor and genuinely hard to read outdoors;
                          // primaryDark is ~9:1.
                          style: AppTextStyles.labelLarge
                              .copyWith(color: AppColors.primaryDark),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Review them all in one go',
                          style: AppTextStyles.bodySmall.copyWith(
                            color:
                                AppColors.primaryDark.withValues(alpha: 0.72),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded,
                      color: AppColors.primaryDark.withValues(alpha: 0.6)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Jump back in ─────────────────────────────────────────────────────────────

/// Quizzes the user has already started, most useful first.
///
/// Deliberately not a material list. It is keyed on *sets the user has
/// touched*, which is the one thing neither the Materials tab nor the Home
/// rail surfaces — above all a paused attempt, which was previously buried a
/// tap deep in the saved-quizzes screen with no sign from here that it existed.
class _JumpBackIn extends ConsumerWidget {
  const _JumpBackIn();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quizzes = ref.watch(savedQuizzesProvider).valueOrNull ?? const [];

    final resumable = orderResumableQuizzes(quizzes);
    if (resumable.isEmpty) return const SizedBox.shrink();
    final items = resumable.take(6).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 28),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: Text('Pick up where you left off',
              style: AppTextStyles.headingMedium),
        ),
        const SizedBox(height: 12),
        SizedBox(
          // The padding and gaps inside a card are fixed; its three text rows
          // are what grow with the reader's system font. The old fixed 104
          // left the two-line title with no room to spare, so the second line
          // was clipped mid-glyph — hence both the slack and the scaling.
          height: 42 + MediaQuery.textScalerOf(context).scale(76),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) => _ResumeCard(quiz: items[i]),
          ),
        ),
      ],
    );
  }
}

class _ResumeCard extends StatelessWidget {
  final SavedQuiz quiz;
  const _ResumeCard({required this.quiz});

  @override
  Widget build(BuildContext context) {
    final inProgress = quiz.hasDraft;
    final accent = inProgress ? AppColors.warning : AppColors.primary;

    return SizedBox(
      width: 232,
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          // Resumes a draft where one exists and starts a clean attempt where
          // it does not — the same call the saved-quizzes screen makes.
          onTap: () => redoSavedQuiz(context, quiz),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      quiz.isMcq ? Icons.quiz_rounded : Icons.edit_note_rounded,
                      size: 16,
                      color: accent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        quiz.materialTitle,
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Text(
                    quiz.title,
                    style: AppTextStyles.labelMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      inProgress
                          ? Icons.play_circle_fill_rounded
                          : Icons.replay_rounded,
                      size: 14,
                      color: accent,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        inProgress
                            ? 'Q${quiz.draftQuestionIndex! + 1} of ${quiz.questionCount}'
                            : quiz.lastScorePct == null
                                ? 'Redo'
                                : 'Last ${quiz.lastScorePct!.round()}%',
                        style: AppTextStyles.caption.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Doorway to the library ───────────────────────────────────────────────────

class _AllMaterialsRow extends StatelessWidget {
  const _AllMaterialsRow();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          // `go`, not `push`: this is a tab, so it should replace the branch
          // rather than stack a second Materials screen over Practice.
          onTap: () => context.go(AppRoutes.materials),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                const Icon(Icons.menu_book_rounded,
                    size: 20, color: AppColors.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'All materials',
                    style: AppTextStyles.labelMedium
                        .copyWith(color: AppColors.textPrimary),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
