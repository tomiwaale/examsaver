import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/offline/connectivity.dart';
import '../../../core/services/haptic_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../../shared/widgets/math_text.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../materials/providers/mastery_provider.dart';
import '../../achievements/providers/achievements_provider.dart';
import '../providers/quiz_draft_provider.dart';
import '../providers/saved_quizzes_provider.dart';
import '../providers/study_set_provider.dart';
import '../services/offline_practice.dart';
import '../widgets/session_scaffolds.dart';
import 'quiz_result_screen.dart';

class FillBlankSessionScreen extends ConsumerWidget {
  final GenerateParams params;
  const FillBlankSessionScreen({super.key, required this.params});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionAsync = ref.watch(fillBlankProvider(params));

    return sessionAsync.when(
      loading: () => SessionLoadingScaffold(
        message: 'Generating questions…',
        stages: kQuestionLoadingStages,
        subtitle: params.materialTitle,
      ),
      error: (e, _) {
        if (e is UpgradeRequiredException) {
          return _FillBlankUpgradeScaffold(error: e);
        }
        return SessionErrorScaffold(
          message: friendlyError(e,
              context: 'fill-blank', action: 'load your questions'),
          onRetry: () => ref.invalidate(fillBlankProvider(params)),
        );
      },
      data: (sessionData) => _FillBlankSession(
        sessionData: sessionData,
        params: params,
      ),
    );
  }
}

class _FillBlankUpgradeScaffold extends ConsumerWidget {
  final UpgradeRequiredException error;
  const _FillBlankUpgradeScaffold({required this.error});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_rounded,
                  size: 56, color: AppColors.primary),
              const SizedBox(height: 20),
              Text(error.message,
                  textAlign: TextAlign.center, style: AppTextStyles.bodyMedium),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => UpgradeGuard.handleBackendUpgradeError(
                  context,
                  ref,
                  reason: error.reason,
                  message: error.message,
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Upgrade',
                    style: TextStyle(color: Colors.white)),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Go back'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Session widget ────────────────────────────────────────────────────────────

class _FillBlankSession extends ConsumerStatefulWidget {
  final FillBlankSessionData sessionData;
  final GenerateParams params;

  const _FillBlankSession({
    required this.sessionData,
    required this.params,
  });

  @override
  ConsumerState<_FillBlankSession> createState() => _FillBlankSessionState();
}

class _FillBlankSessionState extends ConsumerState<_FillBlankSession> {
  final _ctrl = TextEditingController();
  int _index = 0;
  bool _answered = false;
  bool _correct = false;
  int _score = 0;
  int _streakBefore = 0;
  late final List<bool> _questionCorrect;

  /// Start of the current sitting. With [_elapsedBefore], gives the total
  /// active time across paused chunks for the attempt history.
  late DateTime _startedAt;

  /// Active seconds accumulated in earlier sittings of a resumed attempt.
  int _elapsedBefore = 0;

  // Pause/resume: a draft checkpoint is written after every answer, so
  // leaving mid-quiz keeps progress. Answering is gated until the draft
  // lookup settles, so a slow read can't race the first answer.
  bool _draftChecked = false;
  QuizDraft? _pendingDraft;

  List<FillBlankItem> get _items => widget.sessionData.items;
  FillBlankItem get _item => _items[_index];
  String? get _studySetId => widget.sessionData.studySetId;

  @override
  void initState() {
    super.initState();
    _questionCorrect = List.filled(_items.length, false);
    _startedAt = DateTime.now();
    _fetchStreakBefore();
    _loadDraft();
  }

  Future<void> _loadDraft() async {
    final setId = _studySetId;
    if (setId == null) {
      setState(() => _draftChecked = true);
      return;
    }
    QuizDraft? draft;
    try {
      draft = await ref.read(quizDraftProvider(setId).future);
    } catch (_) {
      // Can't read drafts (offline, etc.) — run the quiz normally.
    }
    if (!mounted) return;
    setState(() {
      // A draft for a different question list (e.g. quiz regenerated) is
      // unusable — discard rather than resuming into the wrong questions.
      _pendingDraft =
          draft != null && draft.totalQuestions == _items.length ? draft : null;
      _draftChecked = true;
    });
  }

  void _resumeFromDraft() {
    final draft = _pendingDraft!;
    final saved = draft.fillBlankCorrect;
    // Questions before the resume point are answered and graded; the resume
    // point itself is always re-answered fresh.
    final resumeIndex = draft.currentIndex.clamp(0, _items.length - 1);
    for (var i = 0; i < _items.length; i++) {
      _questionCorrect[i] = i < resumeIndex && i < saved.length && saved[i];
    }
    setState(() {
      _index = resumeIndex;
      _score = _questionCorrect.where((c) => c).length;
      _answered = false;
      _correct = false;
      _ctrl.clear();
      _elapsedBefore = draft.elapsedSeconds;
      _startedAt = DateTime.now();
      _pendingDraft = null;
    });
  }

  void _startOver() {
    final setId = _studySetId;
    if (setId != null) deleteQuizDraft(setId);
    setState(() {
      _pendingDraft = null;
      _startedAt = DateTime.now();
    });
  }

  int get _elapsedSeconds =>
      _elapsedBefore + DateTime.now().difference(_startedAt).inSeconds;

  /// Fire-and-forget checkpoint so quitting now loses nothing.
  void _checkpoint() {
    final setId = _studySetId;
    if (setId == null) return;
    saveQuizDraft(
      studySetId: setId,
      setType: 'fill_blank',
      // The just-graded question is done; resume lands on the next one
      // (clamped: pausing after the final answer resumes on that question).
      currentIndex: (_index + 1).clamp(0, _items.length - 1),
      totalQuestions: _items.length,
      state: {'correct': _questionCorrect},
      elapsedSeconds: _elapsedSeconds,
    );
  }

  Future<void> _fetchStreakBefore() async {
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;
      final row = await Supabase.instance.client
          .from('profiles')
          .select('streak')
          .eq('id', userId)
          .single();
      if (mounted) _streakBefore = (row['streak'] as int?) ?? 0;
    } catch (_) {}
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _check() {
    final userAnswer = _ctrl.text.trim().toLowerCase();
    final correct = _item.answer.toLowerCase();
    final isCorrect = userAnswer == correct;
    _questionCorrect[_index] = isCorrect;
    setState(() {
      _answered = true;
      _correct = isCorrect;
      if (isCorrect) _score++;
    });
    _checkpoint();
    isCorrect ? HapticService.answerCorrect() : HapticService.answerWrong();
  }

  void _next() {
    if (_index < _items.length - 1) {
      setState(() {
        _index++;
        _answered = false;
        _correct = false;
        _ctrl.clear();
      });
    } else {
      _finishSession();
    }
  }

  Future<void> _finishSession() async {
    // Each step below stands on its own. They used to share one try block with
    // the streak RPCs at the top, which meant the first failure discarded
    // everything after it — and with no network the first call always fails, so
    // a quiz finished offline lost its results entirely.
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId != null) {
      // 1. The answers. Queued when there is no connection, so nothing that can
      //    throw is allowed to sit in front of it.
      final studySetId = widget.sessionData.studySetId;
      if (studySetId != null) {
        try {
          final questionResults = List.generate(
              _items.length,
              (i) => {
                    'question_index': i,
                    'is_correct': _questionCorrect[i],
                  });
          // Attempt is complete — the paused-progress draft is obsolete.
          await deleteQuizDraft(studySetId);
          ref.invalidate(quizDraftProvider(studySetId));
          await submitQuizResults(
            studySetId: studySetId,
            results: questionResults,
            durationSeconds: _elapsedSeconds,
          );
          // Score history just changed — refresh the saved-quizzes lists.
          invalidateSavedQuizzes(ref, materialId: widget.params.materialId);
          ref.invalidate(quizAttemptsProvider(studySetId));
        } catch (e) {
          debugPrint('[fill-blank] recording results failed: $e');
        }
      }

      // 2. Streak, XP and the activity feed — one idempotent call, queued when
      //    offline and credited to the day the user actually studied.
      try {
        await submitSessionCompletion(
          xp: 5,
          activityType: 'quiz_completed',
          activityMetadata: {
            'title': widget.params.materialTitle?.isNotEmpty == true
                ? widget.params.materialTitle
                : 'Fill-in-the-blank Quiz',
            'score': _score,
            'total': _items.length,
          },
        );
      } catch (e) {
        debugPrint('[fill-blank] session completion failed: $e');
      }

      // 3. The streak celebration needs the server's new number, so offline it
      //    is simply skipped. The streak itself is still credited when the
      //    queue drains; only the confetti waits.
      //
      //    The connectivity check is what makes that true. Without it this
      //    was still attempted offline and merely caught, leaving an
      //    unbounded await between the last answer and the results screen.
      if (ConnectivityService.isOnline.value) {
        try {
          final row = await Supabase.instance.client
              .from('profiles')
              .select('streak')
              .eq('id', userId)
              .single()
              .timeout(const Duration(seconds: 8));
          final streakNow = (row['streak'] as int?) ?? 0;
          await NotificationService.onStreakUpdated(
            oldStreak: _streakBefore,
            newStreak: streakNow,
          );
          if (mounted) {
            await checkStreakBadges(streakNow, context: context, ref: ref);
          }
          if (mounted) {
            await checkCardsMasteredBadge(context: context, ref: ref);
          }
        } catch (e) {
          debugPrint('[fill-blank] streak celebration skipped: $e');
        }
      }
    }

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (ctx) {
          // Invalidate mastery providers so the updated % is shown on return
          ProviderScope.containerOf(ctx)
              .invalidate(allMaterialsMasteryProvider);
          if (widget.params.materialId.isNotEmpty) {
            ProviderScope.containerOf(ctx)
                .invalidate(materialMasteryProvider(widget.params.materialId));
          }
          return QuizResultScreen.fillBlank(
            score: _score,
            total: _items.length,
            shareConfig: widget.params.materialId.isEmpty
                ? null
                : ResultShareConfig(
                    setType: 'fill_blank',
                    materialId: widget.params.materialId,
                    studySetId: widget.sessionData.studySetId,
                    materialTitle: widget.params.materialTitle,
                  ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Hold the first question until the draft lookup settles, then offer to
    // resume — this ordering means the choice can never race an answer.
    if (!_draftChecked) {
      return const SessionLoadingScaffold(message: 'Loading…');
    }
    final draft = _pendingDraft;
    if (draft != null) {
      return SessionResumeScaffold(
        resumeQuestion: draft.currentIndex.clamp(0, _items.length - 1) + 1,
        totalQuestions: _items.length,
        onResume: _resumeFromDraft,
        onStartOver: _startOver,
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Question ${_index + 1}/${_items.length}',
          style: AppTextStyles.labelLarge,
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: (_index + 1) / _items.length,
                minHeight: 5,
                backgroundColor: AppColors.surfaceVariant,
                valueColor: const AlwaysStoppedAnimation(AppColors.accent),
              ),
            ),
            const SizedBox(height: 32),
            const Text('Fill in the blank', style: AppTextStyles.overline),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(20),
              ),
              child:
                  MathText(_item.sentence, style: AppTextStyles.headingSmall),
            ),
            if (_item.context != null) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: MathText(_item.context!,
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary)),
              ),
            ],
            const SizedBox(height: 24),
            TextField(
              controller: _ctrl,
              enabled: !_answered,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (!_answered) _check();
              },
              decoration: InputDecoration(
                hintText: 'Type your answer…',
                filled: true,
                fillColor: _answered
                    ? (_correct
                        ? AppColors.success.withValues(alpha: 0.08)
                        : AppColors.error.withValues(alpha: 0.08))
                    : AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: _answered
                        ? (_correct ? AppColors.success : AppColors.error)
                        : AppColors.border,
                    width: 1.5,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                suffixIcon: _answered
                    ? Icon(
                        _correct
                            ? Icons.check_circle_rounded
                            : Icons.cancel_rounded,
                        color: _correct ? AppColors.success : AppColors.error,
                      )
                    : null,
              ),
            ),
            if (_answered && !_correct) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.info.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: AppColors.info.withValues(alpha: 0.2)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.lightbulb_rounded,
                        color: AppColors.info, size: 18),
                    const SizedBox(width: 10),
                    Text('Correct answer: ${_item.answer}',
                        style: AppTextStyles.bodyMedium
                            .copyWith(color: AppColors.info)),
                  ],
                ),
              ),
            ],
            const Spacer(),
            if (!_answered)
              ExamSaverButton(label: 'Check Answer', onTap: _check)
            else
              ExamSaverButton(
                label: _index < _items.length - 1 ? 'Next →' : 'Finish',
                onTap: _next,
              ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
