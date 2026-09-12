import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/haptic_service.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/challenge_models.dart';
import '../providers/challenge_provider.dart';

class ChallengeLiveScreen extends ConsumerStatefulWidget {
  final String sessionId;

  const ChallengeLiveScreen({
    super.key,
    required this.sessionId,
  });

  @override
  ConsumerState<ChallengeLiveScreen> createState() =>
      _ChallengeLiveScreenState();
}

class _ChallengeLiveScreenState extends ConsumerState<ChallengeLiveScreen> {
  Timer? _ticker;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref
          .read(challengeProvider.notifier)
          .loadLiveSession(widget.sessionId),
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    ref.read(challengeProvider.notifier).unsubscribe();
    super.dispose();
  }

  Future<void> _confirmLeave() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave match?'),
        content: const Text(
          'The clock keeps running, so any question that passes while you\'re away is scored as unanswered. You can rejoin from Home or your Social inbox before time is up.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Stay'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Leave',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) context.popOr(AppRoutes.social);
  }

  Future<void> _onTick() async {
    if (!mounted) return;
    setState(() {});

    final state = ref.read(challengeProvider);
    final session = state.session;
    if (session == null || session.startedAt == null) return;
    // Don't fire completion before questions are loaded — prevents false 0-0 ties
    // when the live screen mounts before the data fetch completes.
    if (state.questions.isEmpty) return;

    final totalDuration = Duration(
      seconds: session.questionCount * session.timePerQuestion,
    );
    final endAt = session.startedAt!.add(totalDuration);

    if (!_finishing && DateTime.now().toUtc().isAfter(endAt)) {
      _finishing = true;
      await ref
          .read(challengeProvider.notifier)
          .completeSessionIfFinished(session.id);
      if (mounted) {
        context.go('/challenge/result/${session.id}');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ChallengeState>(challengeProvider, (previous, next) {
      final session = next.session;
      if (session == null || !mounted) return;
      if (session.status == 'completed') {
        context.go('/challenge/result/${session.id}');
      }
    });

    final state = ref.watch(challengeProvider);
    final session = state.session;

    if (state.loading && session == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (session == null || session.startedAt == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Live Challenge')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              state.error ?? 'Challenge session is not ready yet.',
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyMedium.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ),
      );
    }

    final now = DateTime.now().toUtc();
    final elapsed = now.difference(session.startedAt!);
    final questionDuration = Duration(seconds: session.timePerQuestion);
    final currentIndex = (elapsed.inSeconds ~/ session.timePerQuestion)
        .clamp(0, session.questionCount - 1);

    if (currentIndex >= state.questions.length) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final question = state.questions[currentIndex];
    final questionStart = session.startedAt!
        .add(Duration(seconds: currentIndex * session.timePerQuestion));
    final questionEnd = questionStart.add(questionDuration);
    final secondsLeft =
        questionEnd.difference(now).inSeconds.clamp(0, session.timePerQuestion);
    final myAnswer = state.myAnswers[question.id];
    final opponentAnswered = state.opponentAnswers.containsKey(question.id);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(bottom: BorderSide(color: AppColors.border)),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: _confirmLeave,
                        icon: const Icon(Icons.close_rounded),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              session.displayTopic,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.headingSmall,
                            ),
                            Text(
                              'Question ${currentIndex + 1} of ${state.questions.length}',
                              style: AppTextStyles.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      _TimerBadge(secondsLeft: secondsLeft),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _ScoreChip(
                          label: 'You',
                          score: state.myScore,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ScoreChip(
                          label: _opponentName(session),
                          score: state.opponentScore,
                          color: AppColors.accent,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: (currentIndex + 1) / state.questions.length,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(999),
                      backgroundColor: AppColors.surfaceVariant,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                          AppColors.primary),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        question.question,
                        style:
                            AppTextStyles.headingMedium.copyWith(height: 1.35),
                      ),
                    ),
                    const SizedBox(height: 18),
                    ...List.generate(question.options.length, (index) {
                      final revealed = myAnswer != null || secondsLeft == 0;
                      final isCorrectOption = index == question.correctIndex;

                      final _AnswerState optionState;
                      if (!revealed) {
                        optionState = _AnswerState.idle;
                      } else if (myAnswer != null &&
                          index == myAnswer.selectedIndex) {
                        optionState = myAnswer.isCorrect
                            ? _AnswerState.correct
                            : _AnswerState.wrong;
                      } else if (isCorrectOption &&
                          (myAnswer == null || !myAnswer.isCorrect)) {
                        optionState = _AnswerState.reveal;
                      } else {
                        optionState = _AnswerState.idle;
                      }

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _AnswerOption(
                          label: question.options[index],
                          state: optionState,
                          onTap: revealed
                              ? null
                              : () async {
                                  final isCorrect =
                                      index == question.correctIndex;
                                  unawaited(isCorrect
                                      ? HapticService.answerCorrect()
                                      : HapticService.answerWrong());
                                  final spent = now
                                      .difference(questionStart)
                                      .inMilliseconds
                                      .clamp(
                                          0, session.timePerQuestion * 1000);
                                  await ref
                                      .read(challengeProvider.notifier)
                                      .submitAnswer(
                                        sessionId: session.id,
                                        question: question,
                                        selectedIndex: index,
                                        timeTakenMs: spent,
                                        timeLimitSeconds:
                                            session.timePerQuestion,
                                      );
                                  if (mounted) setState(() {});
                                },
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    _LiveStatusCard(
                      myAnswer: myAnswer,
                      opponentAnswered: opponentAnswered,
                      secondsLeft: secondsLeft,
                      reference: question.reference,
                      isLastQuestion:
                          currentIndex >= state.questions.length - 1,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? get _currentUserId => Supabase.instance.client.auth.currentUser?.id;

  String _opponentName(ChallengeSession session) {
    final me = _currentUserId;
    if (me == session.challengerId) {
      return session.opponentName ?? 'Opponent';
    }
    return session.challengerName ?? 'Opponent';
  }
}

class _TimerBadge extends StatelessWidget {
  final int secondsLeft;

  const _TimerBadge({required this.secondsLeft});

  @override
  Widget build(BuildContext context) {
    final color = secondsLeft <= 5 ? AppColors.error : AppColors.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, color: color, size: 16),
          const SizedBox(width: 6),
          Text(
            '${secondsLeft}s',
            style: AppTextStyles.labelLarge.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _ScoreChip extends StatelessWidget {
  final String label;
  final int score;
  final Color color;

  const _ScoreChip({
    required this.label,
    required this.score,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTextStyles.bodySmall),
          const SizedBox(height: 4),
          Text(
            '$score pts',
            style: AppTextStyles.headingSmall.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

enum _AnswerState { idle, correct, wrong, reveal }

class _AnswerOption extends StatelessWidget {
  final String label;
  final _AnswerState state;
  final VoidCallback? onTap;

  const _AnswerOption({
    required this.label,
    required this.state,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final (Color bgColor, Color borderColor, Color textColor, IconData? icon) =
        switch (state) {
      _AnswerState.correct => (
          AppColors.success.withValues(alpha: 0.12),
          AppColors.success,
          AppColors.success,
          Icons.check_circle_rounded,
        ),
      _AnswerState.wrong => (
          AppColors.error.withValues(alpha: 0.10),
          AppColors.error,
          AppColors.error,
          Icons.cancel_rounded,
        ),
      _AnswerState.reveal => (
          AppColors.success.withValues(alpha: 0.08),
          AppColors.success.withValues(alpha: 0.5),
          AppColors.success,
          Icons.check_circle_outline_rounded,
        ),
      _AnswerState.idle => (
          AppColors.surface,
          AppColors.border,
          AppColors.textPrimary,
          null,
        ),
    };

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: borderColor,
            width: state == _AnswerState.idle ? 1 : 1.6,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: AppTextStyles.bodyMedium.copyWith(color: textColor),
              ),
            ),
            if (icon != null) Icon(icon, color: borderColor),
          ],
        ),
      ),
    );
  }
}

class _LiveStatusCard extends StatelessWidget {
  final ChallengeAnswer? myAnswer;
  final bool opponentAnswered;
  final int secondsLeft;
  final String? reference;
  final bool isLastQuestion;

  const _LiveStatusCard({
    required this.myAnswer,
    required this.opponentAnswered,
    required this.secondsLeft,
    required this.isLastQuestion,
    this.reference,
  });

  @override
  Widget build(BuildContext context) {
    final revealed = myAnswer != null || secondsLeft == 0;
    final lines = <String>[
      if (myAnswer == null && secondsLeft > 0)
        'Pick an answer before the timer hits zero.',
      if (myAnswer != null)
        myAnswer!.isCorrect
            ? 'Nice one — you earned ${myAnswer!.points} points.'
            : 'Not this time. The correct answer is highlighted above.',
      if (myAnswer == null && secondsLeft == 0)
        'Time is up. The correct answer is highlighted above.',
      opponentAnswered
          ? 'Your opponent has answered.'
          : 'Your opponent is still thinking.',
      if (revealed)
        isLastQuestion
            ? 'Wrapping up in ${secondsLeft}s…'
            : 'Next question in ${secondsLeft}s…',
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...lines.map(
            (line) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                line,
                style: AppTextStyles.bodyMedium.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ),
          if (myAnswer != null && reference != null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.format_quote_rounded,
                    color: AppColors.textSecondary, size: 14),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    reference!,
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
