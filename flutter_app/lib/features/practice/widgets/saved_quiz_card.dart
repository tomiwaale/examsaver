import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_access.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/saved_quiz.dart';
import '../services/library_sync.dart';
import '../providers/saved_quizzes_provider.dart';
import '../providers/study_set_provider.dart';

/// Opens a saved quiz for a fresh attempt — same questions, cleared answers.
void redoSavedQuiz(BuildContext context, SavedQuiz quiz) {
  final route = quiz.isMcq ? 'mcq' : 'fill-blank';
  context.push(
    '/practice/$route/${quiz.materialId}',
    extra: GenerateParams(
      materialId: quiz.materialId,
      studySetId: quiz.id,
      materialTitle: quiz.materialTitle,
      difficulty: quiz.difficulty,
      usmleMode: quiz.usmleMode,
    ),
  );
}

/// One saved quiz in the library, with its score history at a glance.
class SavedQuizCard extends ConsumerWidget {
  final SavedQuiz quiz;

  /// Hidden inside a material's own section, where it would just repeat
  /// the material name on every row.
  final bool showMaterialName;

  const SavedQuizCard({
    super.key,
    required this.quiz,
    this.showMaterialName = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => redoSavedQuiz(context, quiz),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: (quiz.isMcq ? AppColors.info : AppColors.warning)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    quiz.isMcq ? Icons.quiz_rounded : Icons.edit_note_rounded,
                    color: quiz.isMcq ? AppColors.info : AppColors.warning,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        quiz.title,
                        style: AppTextStyles.labelLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _subtitle(),
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 10),
                      _ScoreRow(quiz: quiz),
                    ],
                  ),
                ),
                _QuizMenu(quiz: quiz),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _subtitle() {
    final parts = <String>[
      '${quiz.questionCount} ${quiz.questionCount == 1 ? 'question' : 'questions'}',
      quiz.typeLabel,
    ];
    if (showMaterialName && quiz.materialTitle.isNotEmpty) {
      parts.insert(0, quiz.materialTitle);
    }
    return parts.join(' • ');
  }
}

// ── Score summary ─────────────────────────────────────────────────────────────

class _ScoreRow extends StatelessWidget {
  final SavedQuiz quiz;
  const _ScoreRow({required this.quiz});

  @override
  Widget build(BuildContext context) {
    // A paused attempt outranks everything else — resuming it is the one
    // thing the user most likely came back to do.
    final draftPill = quiz.hasDraft
        ? _Pill(
            label:
                'In progress · Q${quiz.draftQuestionIndex! + 1} of ${quiz.questionCount}',
            color: AppColors.primary,
            icon: Icons.pause_circle_outline_rounded,
          )
        : null;

    if (!quiz.hasBeenAttempted) {
      return Row(
        children: [
          draftPill ??
              const _Pill(
                label: 'Not attempted yet',
                color: AppColors.textSecondary,
                icon: Icons.play_circle_outline_rounded,
              ),
        ],
      );
    }

    final best = quiz.bestScorePct ?? 0;
    final last = quiz.lastScorePct ?? 0;

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        if (draftPill != null) draftPill,
        _Pill(
          label: 'Best ${best.round()}%',
          color: _scoreColor(best),
          icon: Icons.emoji_events_rounded,
        ),
        _Pill(
          label: 'Last ${last.round()}%',
          color: AppColors.textSecondary,
          icon: quiz.isImproving
              ? Icons.trending_up_rounded
              : Icons.history_rounded,
        ),
        _Pill(
          label:
              '${quiz.attemptCount} ${quiz.attemptCount == 1 ? 'attempt' : 'attempts'}',
          color: AppColors.textSecondary,
          icon: Icons.repeat_rounded,
        ),
      ],
    );
  }
}

Color _scoreColor(double pct) {
  if (pct >= 80) return AppColors.success;
  if (pct >= 50) return AppColors.warning;
  return AppColors.error;
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;

  const _Pill({required this.label, required this.color, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Overflow menu ─────────────────────────────────────────────────────────────

class _QuizMenu extends ConsumerWidget {
  final SavedQuiz quiz;
  const _QuizMenu({required this.quiz});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded,
          size: 20, color: AppColors.textSecondary),
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: (value) async {
        switch (value) {
          case 'redo':
            redoSavedQuiz(context, quiz);
          case 'history':
            await showQuizHistorySheet(context, quiz);
          case 'rename':
            await _rename(context, ref);
          case 'offline':
            await _toggleOffline(context, ref);
          case 'delete':
            await _confirmDelete(context, ref);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'redo',
          child: quiz.hasDraft
              ? const _MenuRow(
                  icon: Icons.play_arrow_rounded, label: 'Resume quiz')
              : const _MenuRow(icon: Icons.replay_rounded, label: 'Redo quiz'),
        ),
        if (quiz.hasBeenAttempted)
          const PopupMenuItem(
            value: 'history',
            child: _MenuRow(
                icon: Icons.timeline_rounded, label: 'Attempt history'),
          ),
        const PopupMenuItem(
          value: 'rename',
          child: _MenuRow(icon: Icons.edit_rounded, label: 'Rename'),
        ),
        // Offline study is a premium entitlement, so the control only exists
        // where it would do something.
        if (OfflineAccess.enabled)
          PopupMenuItem(
            value: 'offline',
            child: OfflineStore.isPinned(quiz.id)
                ? const _MenuRow(
                    icon: Icons.offline_pin_rounded,
                    label: 'Stop keeping offline')
                : const _MenuRow(
                    icon: Icons.download_for_offline_outlined,
                    label: 'Keep offline'),
          ),
        const PopupMenuItem(
          value: 'delete',
          child: _MenuRow(
            icon: Icons.delete_outline_rounded,
            label: 'Delete',
            color: AppColors.error,
          ),
        ),
      ],
    );
  }

  /// Pin or unpin this quiz for offline study.
  ///
  /// A pin taken with no connection still sticks — the next sync honours it —
  /// so the confirmation has to distinguish "it's on your device now" from
  /// "it will be", rather than claiming the first in both cases.
  Future<void> _toggleOffline(BuildContext context, WidgetRef ref) async {
    final wasPinned = OfflineStore.isPinned(quiz.id);

    if (wasPinned) {
      await LibrarySync.unpin(quiz.id);
      if (!context.mounted) return;
      _toast(context, 'No longer kept offline');
      return;
    }

    final ready = await LibrarySync.pin(quiz.id);
    if (!context.mounted) return;
    _toast(
      context,
      ready
          ? 'Saved for offline study'
          : "Saved — we'll download it next time you're online",
    );
  }

  void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(text: quiz.title);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Rename quiz', style: AppTextStyles.headingSmall),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(
            hintText: 'e.g. Pharmacology — tricky ones',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (newTitle == null || newTitle.trim().isEmpty) return;
    if (newTitle.trim() == quiz.title) return;

    await renameSavedQuiz(studySetId: quiz.id, title: newTitle);
    invalidateSavedQuizzes(ref, materialId: quiz.materialId);
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Delete quiz?', style: AppTextStyles.headingSmall),
        content: Text(
          'It will be removed from your saved quizzes. Your past scores stay '
          'in your stats.',
          style: AppTextStyles.bodyMedium
              .copyWith(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete',
                style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await deleteSavedQuiz(quiz.id);
    invalidateSavedQuizzes(ref, materialId: quiz.materialId);
  }
}

class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;

  const _MenuRow({required this.icon, required this.label, this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color ?? AppColors.textPrimary),
        const SizedBox(width: 10),
        Text(label,
            style: AppTextStyles.bodyMedium
                .copyWith(color: color ?? AppColors.textPrimary)),
      ],
    );
  }
}

// ── Attempt history sheet ─────────────────────────────────────────────────────

Future<void> showQuizHistorySheet(BuildContext context, SavedQuiz quiz) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _QuizHistorySheet(quiz: quiz),
  );
}

class _QuizHistorySheet extends ConsumerWidget {
  final SavedQuiz quiz;
  const _QuizHistorySheet({required this.quiz});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final attemptsAsync = ref.watch(quizAttemptsProvider(quiz.id));

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(quiz.title, style: AppTextStyles.headingSmall),
                  const SizedBox(height: 2),
                  Text(
                    'Your attempts over time',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            Flexible(
              child: attemptsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Padding(
                  padding: const EdgeInsets.all(30),
                  child: Text(
                    "Couldn't load your attempts.",
                    style: AppTextStyles.bodyMedium
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ),
                data: (attempts) {
                  if (attempts.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(30),
                      child: Text(
                        'No attempts yet — take the quiz to start tracking.',
                        style: AppTextStyles.bodyMedium
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    );
                  }
                  return ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    itemCount: attempts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _AttemptTile(
                      attempt: attempts[i],
                      // Compared against the attempt taken before it.
                      previous:
                          i + 1 < attempts.length ? attempts[i + 1] : null,
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    redoSavedQuiz(context, quiz);
                  },
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  label: const Text('Take it again'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttemptTile extends StatelessWidget {
  final QuizAttempt attempt;
  final QuizAttempt? previous;

  const _AttemptTile({required this.attempt, this.previous});

  @override
  Widget build(BuildContext context) {
    final delta =
        previous == null ? null : attempt.scorePct - previous!.scorePct;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _scoreColor(attempt.scorePct).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '${attempt.scorePct.round()}%',
              style: AppTextStyles.labelMedium
                  .copyWith(color: _scoreColor(attempt.scorePct)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Attempt ${attempt.attemptNumber}',
                    style: AppTextStyles.labelMedium),
                const SizedBox(height: 2),
                Text(
                  '${attempt.correctCount}/${attempt.totalQuestions} correct'
                  '${attempt.durationSeconds != null ? ' • ${_formatDuration(attempt.durationSeconds!)}' : ''}'
                  ' • ${_formatDate(attempt.completedAt)}',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          if (delta != null && delta.abs() >= 0.5)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  delta > 0
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  size: 14,
                  color: delta > 0 ? AppColors.success : AppColors.error,
                ),
                Text(
                  '${delta.abs().round()}',
                  style: AppTextStyles.caption.copyWith(
                    color: delta > 0 ? AppColors.success : AppColors.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

String _formatDuration(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return rest == 0 ? '${minutes}m' : '${minutes}m ${rest}s';
}

String _formatDate(DateTime dt) {
  final diff = DateTime.now().difference(dt);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${dt.day}/${dt.month}/${dt.year}';
}
