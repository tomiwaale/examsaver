import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/offline/connectivity.dart';
import '../../../core/services/haptic_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/onboarding_service.dart';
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

class McqSessionScreen extends ConsumerWidget {
  final GenerateParams params;
  const McqSessionScreen({super.key, required this.params});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionAsync = ref.watch(mcqProvider(params));

    return sessionAsync.when(
      loading: () => SessionLoadingScaffold(
        message: 'Generating questions…',
        stages: kQuestionLoadingStages,
        subtitle: params.materialTitle,
      ),
      error: (e, _) {
        if (e is UpgradeRequiredException) {
          return _UpgradeErrorScaffold(error: e, ref: ref, params: params);
        }
        return SessionErrorScaffold(
          message:
              friendlyError(e, context: 'mcq', action: 'load your questions'),
          onRetry: () => ref.invalidate(mcqProvider(params)),
        );
      },
      data: (session) => _McqSession(
        session: session,
        params: params,
      ),
    );
  }
}

class _UpgradeErrorScaffold extends ConsumerWidget {
  final UpgradeRequiredException error;
  final WidgetRef ref;
  final GenerateParams params;

  const _UpgradeErrorScaffold({
    required this.error,
    required this.ref,
    required this.params,
  });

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

class _McqSession extends ConsumerStatefulWidget {
  final McqSession session;
  final GenerateParams params;

  const _McqSession({
    required this.session,
    required this.params,
  });

  @override
  ConsumerState<_McqSession> createState() => _McqSessionState();
}

class _McqSessionState extends ConsumerState<_McqSession> {
  int _qIndex = 0;
  int? _selectedOption;
  bool _answered = false;
  int _score = 0;
  late final List<int?> _userAnswers;
  int _streakBefore = 0;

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

  List<McqQuestion> get _questions => widget.session.questions;
  String? get _studySetId => widget.session.studySetId;

  @override
  void initState() {
    super.initState();
    _userAnswers = List.filled(_questions.length, null);
    _startedAt = DateTime.now();
    _fetchStreakBefore();
    _loadDraft();
    _persistFirstSession();
  }

  /// The quiz only becomes resumable once its saved set is loaded. Persisting
  /// it here prevents a close/reopen from generating a second onboarding quiz.
  Future<void> _persistFirstSession() async {
    if (!widget.params.isFirstSession ||
        _studySetId == null ||
        widget.params.materialId.isEmpty) {
      return;
    }
    await OnboardingService.saveActiveFirstQuiz(FirstRunQuiz(
      materialId: widget.params.materialId,
      studySetId: _studySetId!,
      materialTitle: widget.params.materialTitle,
      ungroundedTopic: widget.params.ungroundedTopic,
    ));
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
      _pendingDraft = draft != null && draft.totalQuestions == _questions.length
          ? draft
          : null;
      _draftChecked = true;
    });
  }

  void _resumeFromDraft() {
    final draft = _pendingDraft!;
    final saved = draft.mcqAnswers;
    for (var i = 0; i < _questions.length; i++) {
      _userAnswers[i] = i < saved.length ? saved[i] : null;
    }
    var score = 0;
    for (var i = 0; i < _questions.length; i++) {
      if (_userAnswers[i] == _questions[i].correctIndex) score++;
    }
    final firstUnanswered = _userAnswers.indexOf(null);
    setState(() {
      _score = score;
      if (firstUnanswered == -1) {
        // Paused after answering the last question: show it answered so
        // "Next" finishes the quiz.
        _qIndex = _questions.length - 1;
        _selectedOption = _userAnswers[_qIndex];
        _answered = true;
      } else {
        _qIndex = firstUnanswered;
        _selectedOption = null;
        _answered = false;
      }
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
    final firstUnanswered = _userAnswers.indexOf(null);
    saveQuizDraft(
      studySetId: setId,
      setType: 'mcq',
      currentIndex:
          firstUnanswered == -1 ? _questions.length - 1 : firstUnanswered,
      totalQuestions: _questions.length,
      state: {'answers': _userAnswers},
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

  McqQuestion get _q => _questions[_qIndex];

  void _select(int index) {
    if (_answered) return;
    final correct = index == _q.correctIndex;
    setState(() {
      _selectedOption = index;
      _answered = true;
      _userAnswers[_qIndex] = index;
      if (correct) _score++;
    });
    _checkpoint();
    correct ? HapticService.answerCorrect() : HapticService.answerWrong();
  }

  void _next() {
    if (_qIndex < _questions.length - 1) {
      setState(() {
        _qIndex++;
        _selectedOption = null;
        _answered = false;
      });
    } else {
      _finishSession();
    }
  }

  Future<void> _finishSession() async {
    final results = List.generate(_questions.length, (i) {
      final q = _questions[i];
      return McqAnswerResult(
        question: q.question,
        options: q.options,
        correctIndex: q.correctIndex,
        userIndex: _userAnswers[i],
        explanation: q.explanation,
        reference: q.reference,
      );
    });

    // Each step below stands on its own. They used to share one try block with
    // the streak RPCs at the top, which meant the first failure discarded
    // everything after it — and with no network the first call always fails, so
    // a quiz finished offline lost its results entirely.
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId != null) {
      // 1. The answers. Queued when there is no connection, so nothing that can
      //    throw is allowed to sit in front of it.
      final studySetId = widget.session.studySetId;
      if (studySetId != null) {
        try {
          final questionResults = List.generate(
              _questions.length,
              (i) => {
                    'question_index': i,
                    'is_correct': _userAnswers[i] == _questions[i].correctIndex,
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
          debugPrint('[mcq] recording results failed: $e');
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
                : 'MCQ Quiz',
            'score': _score,
            'total': _questions.length,
          },
        );
      } catch (e) {
        debugPrint('[mcq] session completion failed: $e');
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
          debugPrint('[mcq] streak celebration skipped: $e');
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
          return QuizResultScreen.mcq(
            score: _score,
            total: _questions.length,
            mcqResults: results,
            ungroundedTopic: widget.params.ungroundedTopic,
            isFirstSession: widget.params.isFirstSession,
            shareConfig: widget.params.materialId.isEmpty
                ? null
                : ResultShareConfig(
                    setType: 'mcq',
                    materialId: widget.params.materialId,
                    studySetId: widget.session.studySetId,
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
        resumeQuestion: draft.currentIndex + 1,
        totalQuestions: _questions.length,
        onResume: _resumeFromDraft,
        onStartOver: _startOver,
      );
    }

    final progress = (_qIndex + 1) / _questions.length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Question ${_qIndex + 1}/${_questions.length}',
          style: AppTextStyles.labelLarge,
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Row(
              children: [
                const Icon(Icons.emoji_events_rounded,
                    color: AppColors.gold, size: 18),
                const SizedBox(width: 4),
                Text('$_score pts', style: AppTextStyles.labelLarge),
              ],
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: AppColors.surfaceVariant,
                  valueColor: const AlwaysStoppedAnimation(AppColors.accent),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: MathText(_q.question,
                          style: AppTextStyles.headingSmall),
                    ),
                    const SizedBox(height: 24),
                    ...List.generate(_q.options.length, (i) {
                      Color? borderColor;
                      Color? bg;
                      IconData? trailingIcon;

                      if (_answered) {
                        if (i == _q.correctIndex) {
                          borderColor = AppColors.success;
                          bg = AppColors.success.withValues(alpha: 0.08);
                          trailingIcon = Icons.check_circle_rounded;
                        } else if (i == _selectedOption) {
                          borderColor = AppColors.error;
                          bg = AppColors.error.withValues(alpha: 0.08);
                          trailingIcon = Icons.cancel_rounded;
                        }
                      } else if (_selectedOption == i) {
                        borderColor = AppColors.primary;
                        bg = AppColors.primary.withValues(alpha: 0.06);
                      }

                      return Padding(
                        padding: EdgeInsets.only(
                            bottom: i == _q.options.length - 1 ? 0 : 10),
                        child: GestureDetector(
                          onTap: () => _select(i),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 16),
                            decoration: BoxDecoration(
                              color: bg ?? AppColors.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: borderColor ?? AppColors.border,
                                width: borderColor != null ? 2 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 30,
                                  height: 30,
                                  decoration: const BoxDecoration(
                                    color: AppColors.surfaceVariant,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Center(
                                    child: Text(
                                      String.fromCharCode(65 + i),
                                      style: AppTextStyles.labelMedium,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                    child: MathText(_q.options[i],
                                        style: AppTextStyles.bodyMedium)),
                                if (trailingIcon != null)
                                  Icon(
                                    trailingIcon,
                                    color: i == _q.correctIndex
                                        ? AppColors.success
                                        : AppColors.error,
                                    size: 22,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    if (_answered) ...[
                      const SizedBox(height: 14),
                      if (_q.explanation != null) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.info.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: AppColors.info.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.lightbulb_rounded,
                                      color: AppColors.info, size: 18),
                                  const SizedBox(width: 8),
                                  Text('Explanation',
                                      style: AppTextStyles.labelMedium
                                          .copyWith(color: AppColors.info)),
                                ],
                              ),
                              const SizedBox(height: 8),
                              MathText(_q.explanation!,
                                  style: AppTextStyles.bodySmall
                                      .copyWith(color: AppColors.info)),
                            ],
                          ),
                        ),
                      ],
                      if (_q.reference != null) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceVariant,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.format_quote_rounded,
                                  color: AppColors.textSecondary, size: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _q.reference!,
                                  style: AppTextStyles.bodySmall.copyWith(
                                    color: AppColors.textSecondary,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            if (_answered)
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  border: Border(
                    top: BorderSide(
                        color: AppColors.border.withValues(alpha: 0.6)),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: ExamSaverButton(
                    label: _qIndex < _questions.length - 1
                        ? 'Next Question →'
                        : 'See Results',
                    onTap: _next,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
