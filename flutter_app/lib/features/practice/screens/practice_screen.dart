import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';
import '../providers/saved_quizzes_provider.dart';
import '../providers/study_set_provider.dart';
import '../widgets/explain_sheet.dart';
import '../widgets/topic_quiz_sheet.dart';
import '../../../shared/widgets/fade_slide_in.dart';

class PracticeScreen extends ConsumerWidget {
  const PracticeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materialsAsync = ref.watch(materialsProvider);
    final dueAsync = ref.watch(dueReviewsCountProvider);

    final readyMaterials =
        materialsAsync.valueOrNull?.where((m) => m.isReady).toList() ?? [];
    final dueCount = dueAsync.valueOrNull ?? 0;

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

            // Study without uploading — the fastest path to a first quiz,
            // and where a user lands when their notes don't cover something.
            const SliverToBoxAdapter(child: _QuickStartEntry()),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),

            // Saved quizzes — every generated quiz, redoable
            const SliverToBoxAdapter(child: _SavedQuizzesEntry()),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),

            // Due today banner — only show when there are due reviews
            if (dueCount > 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: AppColors.accentGradient,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.alarm_rounded,
                            color: Colors.white, size: 28),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$dueCount ${dueCount == 1 ? 'card' : 'cards'} due today',
                                style: AppTextStyles.labelLarge
                                    .copyWith(color: Colors.white),
                              ),
                              Text(
                                'Keep your streak alive!',
                                style: AppTextStyles.bodySmall
                                    .copyWith(color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            if (dueCount > 0)
              const SliverToBoxAdapter(child: SizedBox(height: 28)),

            // Section header
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child:
                    Text('Your Materials', style: AppTextStyles.headingMedium),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 14)),

            // Content
            materialsAsync.when(
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(top: 60),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
              error: (e, _) => SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _ErrorCard(
                      message: friendlyError(e,
                          context: 'practice', action: 'load this material')),
                ),
              ),
              data: (_) {
                if (readyMaterials.isEmpty) {
                  return const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: _EmptyState(),
                    ),
                  );
                }
                return SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: EntranceScope(
                    child: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (ctx, i) => Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: FadeSlideIn.listItem(
                            index: i,
                            child: _MaterialPracticeCard(
                                material: readyMaterials[i]),
                          ),
                        ),
                        childCount: readyMaterials.length,
                      ),
                    ),
                  ),
                );
              },
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        ),
      ),
    );
  }
}

// ── Quick start entry ─────────────────────────────────────────────────────────

/// Type a topic, get a quiz. Sits above the material list because a new user
/// has no materials yet, and uploading one takes minutes — this takes seconds.
class _QuickStartEntry extends StatelessWidget {
  const _QuickStartEntry();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => showTopicQuizSheet(context),
              child: Ink(
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.bolt_rounded,
                            color: Colors.white, size: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Quick Quiz',
                              style: AppTextStyles.labelLarge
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
          const SizedBox(height: 10),
          Material(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onLongPress: () => context.push(AppRoutes.savedExplanations),
              onTap: () => showExplainSheet(context),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    const Icon(Icons.lightbulb_rounded,
                        size: 18, color: AppColors.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Explain a concept',
                        style: AppTextStyles.labelMedium
                            .copyWith(color: AppColors.textPrimary),
                      ),
                    ),
                    // Doorway to the saved library. Sits inside the row rather
                    // than taking its own card: it is worthless until the user
                    // has explained something, so it shouldn't compete with
                    // the action that fills it.
                    IconButton(
                      icon: const Icon(Icons.bookmarks_rounded,
                          size: 18, color: AppColors.textMuted),
                      tooltip: 'Saved explanations',
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          context.push(AppRoutes.savedExplanations),
                    ),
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

// ── Saved quizzes entry ───────────────────────────────────────────────────────

/// Doorway to the quiz library. Shows the count so returning users can see
/// their quizzes are still there without opening the screen.
class _SavedQuizzesEntry extends ConsumerWidget {
  const _SavedQuizzesEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quizzes = ref.watch(savedQuizzesProvider).valueOrNull;
    final count = quizzes?.length ?? 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => context.push(AppRoutes.savedQuizzes),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.bookmarks_rounded,
                      color: AppColors.primary, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Saved Quizzes',
                          style: AppTextStyles.labelLarge),
                      Text(
                        count == 0
                            ? 'Your generated quizzes land here'
                            : '$count saved • tap to redo any of them',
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
    );
  }
}

// ── Material practice card ────────────────────────────────────────────────────

class _MaterialPracticeCard extends ConsumerWidget {
  final MaterialModel material;
  const _MaterialPracticeCard({required this.material});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(studySetStatusProvider(material.id)).valueOrNull ??
        const StudySetStatus();

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title row
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    material.isPdf
                        ? Icons.picture_as_pdf_rounded
                        : material.isImage
                            ? Icons.image_rounded
                            : Icons.description_rounded,
                    color: AppColors.primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        material.title,
                        style: AppTextStyles.labelLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        material.fileExtension.isEmpty
                            ? 'Ready to practice'
                            : '${material.fileExtension.toUpperCase()} • Ready to practice',
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const Divider(height: 1, color: AppColors.divider),

          // Mode buttons — row 1: quiz modes
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: Row(
              children: [
                _ModeButton(
                  icon: Icons.style_rounded,
                  label: 'Flashcards',
                  color: AppColors.primary,
                  hasContent: status.hasFlashcards,
                  onTap: () => _showOptionsSheet(
                    context,
                    ref,
                    material.id,
                    material.title,
                    'flashcards',
                    hasExisting: status.hasFlashcards,
                  ),
                ),
                const SizedBox(width: 8),
                _ModeButton(
                  icon: Icons.quiz_rounded,
                  label: 'MCQ',
                  color: AppColors.info,
                  hasContent: status.hasMcq,
                  onTap: () => _showOptionsSheet(
                    context,
                    ref,
                    material.id,
                    material.title,
                    'mcq',
                    hasExisting: status.hasMcq,
                  ),
                ),
                const SizedBox(width: 8),
                _ModeButton(
                  icon: Icons.edit_note_rounded,
                  label: 'Fill Blank',
                  color: AppColors.warning,
                  hasContent: status.hasFillBlank,
                  onTap: () => _showOptionsSheet(
                    context,
                    ref,
                    material.id,
                    material.title,
                    'fill-blank',
                    hasExisting: status.hasFillBlank,
                  ),
                ),
              ],
            ),
          ),

          // Mode buttons — row 2: read/explore modes
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Row(
              children: [
                _ModeButton(
                  icon: Icons.summarize_rounded,
                  label: 'Summary',
                  color: AppColors.success,
                  hasContent: status.hasSummary,
                  onTap: () => context.push(
                    '/practice/summary/${material.id}',
                    extra: GenerateParams(
                      materialId: material.id,
                      materialTitle: material.title,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _ModeButton(
                  icon: Icons.chat_bubble_outline_rounded,
                  label: 'Chat',
                  color: AppColors.accent,
                  onTap: () => context.push('/chat/${material.id}'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showOptionsSheet(
    BuildContext context,
    WidgetRef ref,
    String materialId,
    String materialTitle,
    String mode, {
    required bool hasExisting,
  }) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _GenerateOptionsSheet(
        materialId: materialId,
        materialTitle: materialTitle,
        mode: mode,
        hasExisting: hasExisting,
      ),
    );
  }
}

// ── Generate options bottom sheet ─────────────────────────────────────────────

class _GenerateOptionsSheet extends ConsumerStatefulWidget {
  final String materialId;
  final String materialTitle;
  final String mode; // 'mcq' | 'flashcards' | 'fill-blank'
  final bool hasExisting;

  const _GenerateOptionsSheet({
    required this.materialId,
    required this.materialTitle,
    required this.mode,
    required this.hasExisting,
  });

  @override
  ConsumerState<_GenerateOptionsSheet> createState() =>
      _GenerateOptionsSheetState();
}

class _GenerateOptionsSheetState extends ConsumerState<_GenerateOptionsSheet> {
  String _difficulty = 'basic';
  bool _usmleMode = false;
  bool _showGenerateForm = false;

  @override
  Widget build(BuildContext context) {
    final limits = ref.watch(planLimitsProvider);
    final showForm = !widget.hasExisting || _showGenerateForm;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
          20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _modeLabel(widget.mode),
            style: AppTextStyles.headingSmall,
          ),
          const SizedBox(height: 4),
          Text(
            widget.hasExisting
                ? 'Questions ready — practice now or generate new ones'
                : 'Choose options before generating',
            style:
                const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 24),

          // ── "Practice Now" path — only when cached content exists ──
          if (widget.hasExisting && !_showGenerateForm) ...[
            if (widget.mode == 'flashcards') ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.12),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Spaced Repetition',
                      style: AppTextStyles.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Cards not yet due are never shown — spaced repetition schedules when each card comes back.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: () =>
                            _practiceNow(FlashcardStudyMode.dueOnly),
                        icon: const Icon(Icons.schedule_rounded,
                            color: Colors.white),
                        label: const Text(
                          'Review Due Cards',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () => _practiceNow(FlashcardStudyMode.allCards),
                  icon: const Icon(Icons.layers_rounded,
                      color: AppColors.primary),
                  label: const Text(
                    'Study All Cards',
                    style: TextStyle(
                        color: AppColors.primary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.primary),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ] else ...[
              SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: () => _practiceNow(),
                  icon:
                      const Icon(Icons.play_arrow_rounded, color: Colors.white),
                  label: const Text(
                    'Practice Now',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextButton(
              onPressed: () => setState(() => _showGenerateForm = true),
              child: const Text(
                'Generate new questions',
                style: TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w500),
              ),
            ),
          ],

          // ── Generate form ──
          if (showForm) ...[
            // Back link when switching from "practice now" view
            if (widget.hasExisting) ...[
              GestureDetector(
                onTap: () => setState(() => _showGenerateForm = false),
                child: const Row(
                  children: [
                    Icon(Icons.arrow_back_rounded,
                        size: 16, color: AppColors.textSecondary),
                    SizedBox(width: 4),
                    Text('Back',
                        style: TextStyle(
                            fontSize: 13, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],

            // Difficulty selector
            const Text('Difficulty', style: AppTextStyles.labelLarge),
            const SizedBox(height: 10),
            Row(
              children: [
                _DifficultyChip(
                  label: 'Basic',
                  value: 'basic',
                  selected: _difficulty,
                  onTap: (v) => setState(() => _difficulty = v),
                  locked: false,
                ),
                const SizedBox(width: 8),
                _DifficultyChip(
                  label: 'Easy',
                  value: 'easy',
                  selected: _difficulty,
                  onTap: (v) async {
                    if (!limits.canSetDifficulty) {
                      final ok =
                          await UpgradeGuard.checkDifficulty(context, ref);
                      if (ok && mounted) setState(() => _difficulty = v);
                    } else {
                      setState(() => _difficulty = v);
                    }
                  },
                  locked: !limits.canSetDifficulty,
                ),
                const SizedBox(width: 8),
                _DifficultyChip(
                  label: 'Medium',
                  value: 'medium',
                  selected: _difficulty,
                  onTap: (v) async {
                    if (!limits.canSetDifficulty) {
                      final ok =
                          await UpgradeGuard.checkDifficulty(context, ref);
                      if (ok && mounted) setState(() => _difficulty = v);
                    } else {
                      setState(() => _difficulty = v);
                    }
                  },
                  locked: !limits.canSetDifficulty,
                ),
                const SizedBox(width: 8),
                _DifficultyChip(
                  label: 'Hard',
                  value: 'hard',
                  selected: _difficulty,
                  onTap: (v) async {
                    if (!limits.canSetDifficulty) {
                      final ok =
                          await UpgradeGuard.checkDifficulty(context, ref);
                      if (ok && mounted) setState(() => _difficulty = v);
                    } else {
                      setState(() => _difficulty = v);
                    }
                  },
                  locked: !limits.canSetDifficulty,
                ),
              ],
            ),

            // USMLE toggle — only for MCQ
            if (widget.mode == 'mcq') ...[
              const SizedBox(height: 24),
              GestureDetector(
                onTap: () async {
                  if (!limits.canUsmleMode) {
                    final ok = await UpgradeGuard.checkUsmleMode(context, ref);
                    if (ok && mounted) setState(() => _usmleMode = !_usmleMode);
                  } else {
                    setState(() => _usmleMode = !_usmleMode);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _usmleMode
                        ? AppColors.primary.withValues(alpha: 0.06)
                        : AppColors.surfaceVariant,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _usmleMode
                          ? AppColors.primary.withValues(alpha: 0.3)
                          : AppColors.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.medical_services_outlined,
                        size: 20,
                        color: _usmleMode
                            ? AppColors.primary
                            : AppColors.textSecondary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Text('USMLE Clinical Mode',
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary)),
                                if (!limits.canUsmleMode) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.gold
                                          .withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text('Premium',
                                        style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.gold)),
                                  ),
                                ],
                              ],
                            ),
                            const Text(
                              'Board-style case vignettes from your notes',
                              style: TextStyle(
                                  fontSize: 11, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _usmleMode,
                        onChanged: null,
                        activeThumbColor: AppColors.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ],

            const SizedBox(height: 28),

            SizedBox(
              height: 52,
              child: ElevatedButton(
                onPressed: _startSession,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  'Generate & Start ${_modeLabel(widget.mode)}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Navigate immediately using cached content (default params → hits cache).
  void _practiceNow([FlashcardStudyMode mode = FlashcardStudyMode.dueOnly]) {
    Navigator.of(context).pop();
    context.push(
      '/practice/${widget.mode}/${widget.materialId}',
      extra: GenerateParams(
        materialId: widget.materialId,
        materialTitle: widget.materialTitle,
        flashcardMode:
            widget.mode == 'flashcards' ? mode : FlashcardStudyMode.allCards,
      ),
    );
  }

  /// Navigate with user-selected difficulty/USMLE — always triggers fresh AI generation.
  void _startSession() {
    final params = GenerateParams(
      materialId: widget.materialId,
      materialTitle: widget.materialTitle,
      difficulty: _difficulty,
      usmleMode: _usmleMode,
      // pass count=null so the server uses its default, but non-basic params
      // bypass the cache in the provider
    );

    Navigator.of(context).pop();

    context.push(
      '/practice/${widget.mode}/${widget.materialId}',
      extra: params,
    );
  }

  String _modeLabel(String mode) => switch (mode) {
        'mcq' => 'MCQ Quiz',
        'flashcards' => 'Flashcards',
        'fill-blank' => 'Fill in the Blank',
        _ => 'Practice',
      };
}

// ── Difficulty chip ───────────────────────────────────────────────────────────

class _DifficultyChip extends StatelessWidget {
  final String label;
  final String value;
  final String selected;
  final void Function(String) onTap;
  final bool locked;

  const _DifficultyChip({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
    required this.locked,
  });

  @override
  Widget build(BuildContext context) {
    final isSelected = selected == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => onTap(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.primary : AppColors.surfaceVariant,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? AppColors.primary : AppColors.border,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? Colors.white : AppColors.textSecondary,
                ),
              ),
              if (locked && value != 'basic')
                Positioned(
                  top: 0,
                  right: 4,
                  child: Icon(Icons.lock_rounded,
                      size: 10,
                      color: isSelected ? Colors.white60 : AppColors.textMuted),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool hasContent;

  const _ModeButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.hasContent = false,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.2)),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: AppTextStyles.caption.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              if (hasContent)
                Positioned(
                  top: -4,
                  right: 6,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.success,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Empty / error states ──────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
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
            child: const Icon(Icons.menu_book_rounded,
                color: AppColors.primary, size: 32),
          ),
          const SizedBox(height: 16),
          const Text('No materials ready yet',
              style: AppTextStyles.headingSmall, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            'Upload a document and wait for it to finish processing before practising.',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          GestureDetector(
            onTap: () => context.push('/materials/add'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Upload Material',
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String message;
  const _ErrorCard({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: AppColors.error, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message,
                style:
                    AppTextStyles.bodySmall.copyWith(color: AppColors.error)),
          ),
        ],
      ),
    );
  }
}
