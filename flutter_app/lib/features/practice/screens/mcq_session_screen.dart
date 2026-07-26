import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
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
import '../providers/study_set_provider.dart';
import '../widgets/session_scaffolds.dart';
import 'quiz_result_screen.dart';

class McqSessionScreen extends ConsumerWidget {
  final GenerateParams params;
  const McqSessionScreen({super.key, required this.params});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionAsync = ref.watch(mcqProvider(params));

    return sessionAsync.when(
      loading: () =>
          const SessionLoadingScaffold(message: 'Generating questions…'),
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

  List<McqQuestion> get _questions => widget.session.questions;

  @override
  void initState() {
    super.initState();
    _userAnswers = List.filled(_questions.length, null);
    _fetchStreakBefore();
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

    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId != null) {
        await Supabase.instance.client
            .rpc('update_streak', params: {'p_user_id': userId});
        await Supabase.instance.client
            .rpc('award_xp', params: {'p_user_id': userId, 'p_amount': 5});
        await Supabase.instance.client.rpc('log_activity', params: {
          'p_user_id': userId,
          'p_type': 'quiz_completed',
          'p_metadata': {
            'title': widget.params.materialTitle?.isNotEmpty == true
                ? widget.params.materialTitle
                : 'MCQ Quiz',
            'score': _score,
            'total': _questions.length,
          },
        });

        // Record per-question mastery + spaced-repetition schedule if we
        // have a study set ID
        final studySetId = widget.session.studySetId;
        if (studySetId != null) {
          final questionResults = List.generate(
              _questions.length,
              (i) => {
                    'question_index': i,
                    'is_correct': _userAnswers[i] == _questions[i].correctIndex,
                  });
          await recordQuizResults(
            studySetId: studySetId,
            results: questionResults,
          );
        }

        final row = await Supabase.instance.client
            .from('profiles')
            .select('streak')
            .eq('id', userId)
            .single();
        final streakNow = (row['streak'] as int?) ?? 0;
        await NotificationService.onStreakUpdated(
          oldStreak: _streakBefore,
          newStreak: streakNow,
        );
        if (mounted) {
          await checkStreakBadges(streakNow, context: context, ref: ref);
        }
        if (mounted) await checkCardsMasteredBadge(context: context, ref: ref);
      }
    } catch (_) {}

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
            shareConfig: widget.params.materialId.isEmpty
                ? null
                : ResultShareConfig(
                    setType: 'mcq',
                    materialId: widget.params.materialId,
                    materialTitle: widget.params.materialTitle,
                  ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
