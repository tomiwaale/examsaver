import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/competition_models.dart';
import '../providers/competition_provider.dart';

class CompetitionLiveScreen extends ConsumerStatefulWidget {
  final CompetitionModel competition;
  const CompetitionLiveScreen({super.key, required this.competition});

  @override
  ConsumerState<CompetitionLiveScreen> createState() =>
      _CompetitionLiveScreenState();
}

class _CompetitionLiveScreenState
    extends ConsumerState<CompetitionLiveScreen> {
  Timer? _ticker;
  bool _submitting = false;
  /// Guards the forfeit RPC so a tick every second can't fire it repeatedly
  /// while the first call is still in flight.
  bool _timingOut = false;

  @override
  void initState() {
    super.initState();
    // Start the attempt on first load
    Future.microtask(() =>
        ref.read(activeAttemptProvider.notifier).startAttempt(widget.competition));

    // Tick every second for the countdown
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      final s = ref.read(activeAttemptProvider);
      if (s.attempt == null || s.attempt!.isComplete || s.submitting) return;

      // Whole attempt over: submit whatever has been recorded.
      if (s.isTimeUp) {
        _doSubmit();
        return;
      }

      // This question's own clock ran out. The server verifies the deadline
      // before forfeiting anything, so this is a request, not a decision.
      if (s.isQuestionTimeUp && !_timingOut) {
        final question = s.currentQuestion;
        if (question == null) return;
        if (s.reveals.containsKey(question.id)) return;
        if (s.selectedAnswers.containsKey(question.id)) return;

        _timingOut = true;
        ref
            .read(activeAttemptProvider.notifier)
            .timeOutCurrentQuestion(question.id)
            .whenComplete(() => _timingOut = false);
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _doSubmit() async {
    if (_submitting) return;
    _submitting = true;
    await ref.read(activeAttemptProvider.notifier).submit();
    if (!mounted) return;
    context.pushReplacement(
      '/competitions/${widget.competition.id}/results',
      extra: widget.competition,
    );
  }

  Future<bool> _confirmLeave() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave quiz?'),
        content: const Text(
          'Your progress will be saved. You can come back and continue '
          'within the competition window.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Stay')),
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Leave',
                  style: TextStyle(color: AppColors.error))),
        ],
      ),
    );
    return confirmed ?? false;
  }

  @override
  Widget build(BuildContext context) {
    // An answer that didn't reach the server isn't recorded — say so rather
    // than letting the student move on thinking it counted.
    ref.listen(activeAttemptProvider, (prev, next) {
      final message = next.error;
      if (message == null || message == prev?.error) return;
      if (next.questions.isEmpty) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppColors.error),
      );
    });

    final s = ref.watch(activeAttemptProvider);

    if (s.loading) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.primary),
              SizedBox(height: 16),
              Text('Loading questions…'),
            ],
          ),
        ),
      );
    }

    if (s.error != null && s.questions.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Quiz')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline_rounded,
                    color: AppColors.error, size: 48),
                const SizedBox(height: 12),
                Text(s.error!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => ref
                      .read(activeAttemptProvider.notifier)
                      .startAttempt(widget.competition),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (s.attempt?.isComplete == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.pushReplacement(
            '/competitions/${widget.competition.id}/results',
            extra: widget.competition,
          );
        }
      });
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }

    final question = s.currentQuestion;
    if (question == null) return const Scaffold();

    final totalQ = s.questions.length;
    final qIndex = s.currentIndex;
    final secondsLeft = s.secondsRemaining;
    final questionSecondsLeft = s.questionSecondsRemaining;
    final progress = (qIndex + 1) / totalQ;
    final selectedAnswer = s.selectedAnswers[question.id];
    final isAnswered = selectedAnswer != null;
    final reveal = s.reveals[question.id];

    final timerColor = secondsLeft < 60
        ? AppColors.error
        : secondsLeft < 180
            ? AppColors.warning
            : AppColors.success;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final router = GoRouter.of(context);
        final leave = await _confirmLeave();
        if (!leave) return;
        router.pop();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              // ── Top bar ─────────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    // Close
                    GestureDetector(
                      onTap: () async {
                        final router = GoRouter.of(context);
                        final leave = await _confirmLeave();
                        if (!leave) return;
                        router.pop();
                      },
                      child: const Icon(Icons.close_rounded,
                          color: AppColors.textSecondary),
                    ),
                    const SizedBox(width: 12),
                    // Progress bar
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: progress,
                              backgroundColor: AppColors.surfaceVariant,
                              valueColor: const AlwaysStoppedAnimation(
                                  AppColors.primary),
                              minHeight: 6,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${qIndex + 1} of $totalQ',
                            style: AppTextStyles.caption,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Timer. With a per-question limit the question's own
                    // clock leads and the overall one sits underneath it.
                    if (questionSecondsLeft != null)
                      _QuestionTimerBadge(
                        seconds: questionSecondsLeft,
                        totalSeconds: secondsLeft,
                      )
                    else
                      _TimerBadge(seconds: secondsLeft, color: timerColor),
                  ],
                ),
              ),

              // ── Question card ────────────────────────────────────────────
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Question number + topic
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Q${qIndex + 1}',
                              style: AppTextStyles.labelMedium
                                  .copyWith(color: AppColors.primary),
                            ),
                          ),
                          if (question.topic != null) ...[
                            const SizedBox(width: 8),
                            Text(question.topic!,
                                style: AppTextStyles.caption),
                          ],
                          const Spacer(),
                          _DifficultyDot(question.difficulty),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Question text
                      Text(
                        question.questionText,
                        style: AppTextStyles.bodyLarge.copyWith(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 24),

                      // Options
                      ...question.options.asMap().entries.map((entry) {
                        final i = entry.key;
                        final opt = entry.value;
                        final label =
                            const ['A', 'B', 'C', 'D'][i];

                        // Nothing is marked right or wrong until the server
                        // has graded the answer and told us which is which.
                        OptionState state;
                        if (reveal == null) {
                          state = OptionState.idle;
                        } else if (i == reveal.correctOption) {
                          state = OptionState.correct;
                        } else if (i == reveal.selectedOption) {
                          state = OptionState.wrong;
                        } else {
                          state = OptionState.idle;
                        }

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _OptionTile(
                            label: label,
                            text: opt,
                            state: state,
                            onTap: isAnswered
                                ? null
                                : () => ref
                                    .read(activeAttemptProvider.notifier)
                                    .answer(question.id, i),
                          ),
                        );
                      }),

                      // Explanation (sent down with the grade, after answering)
                      if (reveal?.timedOut ?? false) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.error.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.timer_off_outlined,
                                  size: 16, color: AppColors.error),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  "Time's up on this one — no answer recorded. "
                                  'The next question starts fresh.',
                                  style: AppTextStyles.caption
                                      .copyWith(color: AppColors.error),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (reveal?.explanation != null &&
                          reveal!.explanation!.isNotEmpty)
                        _ExplanationCard(text: reveal.explanation!),
                    ],
                  ),
                ),
              ),

              // ── Bottom bar ───────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Row(
                  children: [
                    Text(
                      '${s.answeredCount}/$totalQ answered',
                      style: AppTextStyles.bodySmall,
                    ),
                    const Spacer(),
                    if (s.isLastQuestion && isAnswered)
                      ElevatedButton.icon(
                        onPressed:
                            s.submitting ? null : _doSubmit,
                        icon: s.submitting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white),
                              )
                            : const Icon(Icons.check_rounded),
                        label: Text(
                            s.submitting ? 'Submitting…' : 'Submit'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.success,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                      )
                    else if (!s.isLastQuestion && isAnswered)
                      ElevatedButton(
                        onPressed: () =>
                            ref.read(activeAttemptProvider.notifier).next(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('Next'),
                            SizedBox(width: 4),
                            Icon(Icons.arrow_forward_rounded, size: 18),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Option state ──────────────────────────────────────────────────────────────

enum OptionState { idle, correct, wrong }

class _OptionTile extends StatelessWidget {
  final String label;
  final String text;
  final OptionState state;
  final VoidCallback? onTap;

  const _OptionTile({
    required this.label,
    required this.text,
    required this.state,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final (bgColor, borderColor, labelBg, labelFg) = switch (state) {
      OptionState.correct => (
          AppColors.success.withValues(alpha: 0.08),
          AppColors.success,
          AppColors.success,
          Colors.white,
        ),
      OptionState.wrong => (
          AppColors.error.withValues(alpha: 0.08),
          AppColors.error,
          AppColors.error,
          Colors.white,
        ),
      OptionState.idle => (
          AppColors.surface,
          AppColors.border,
          AppColors.surfaceVariant,
          AppColors.textSecondary,
        ),
    };

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: bgColor,
          border: Border.all(color: borderColor, width: 1.5),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            // Label bubble
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: labelBg,
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: AppTextStyles.bodyFont,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: labelFg,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text,
                  style: AppTextStyles.bodyMedium
                      .copyWith(fontWeight: FontWeight.w500)),
            ),
            if (state == OptionState.correct)
              const Icon(Icons.check_circle_rounded,
                  color: AppColors.success, size: 20),
            if (state == OptionState.wrong)
              const Icon(Icons.cancel_rounded,
                  color: AppColors.error, size: 20),
          ],
        ),
      ),
    );
  }
}

// ── Per-question timer badge ─────────────────────────────────────────────────

/// Shown only when the organisation set a timer on each question. The big
/// number is the current question's; the overall attempt time stays visible
/// underneath so a student can still pace the rest of the paper.
class _QuestionTimerBadge extends StatelessWidget {
  final int seconds;
  final int totalSeconds;
  const _QuestionTimerBadge({required this.seconds, required this.totalSeconds});

  Color get _color => seconds <= 5
      ? AppColors.error
      : seconds <= 10
          ? AppColors.warning
          : AppColors.success;

  String get _total {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds.remainder(60);
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: _color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.timer_outlined, size: 14, color: _color),
                const SizedBox(width: 4),
                Text(
                  '${seconds}s',
                  style: AppTextStyles.labelLarge
                      .copyWith(color: _color, fontSize: 15),
                ),
              ],
            ),
            Text(
              '$_total left',
              style: AppTextStyles.caption.copyWith(fontSize: 10),
            ),
          ],
        ),
      );
}

// ── Timer badge ───────────────────────────────────────────────────────────────

class _TimerBadge extends StatelessWidget {
  final int seconds;
  final Color color;
  const _TimerBadge({required this.seconds, required this.color});

  String get _label {
    final m = seconds ~/ 60;
    final s = seconds.remainder(60);
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.timer_outlined, size: 14, color: color),
            const SizedBox(width: 4),
            Text(_label,
                style: AppTextStyles.labelLarge
                    .copyWith(color: color, fontSize: 13)),
          ],
        ),
      );
}

// ── Difficulty dot ────────────────────────────────────────────────────────────

class _DifficultyDot extends StatelessWidget {
  final String difficulty;
  const _DifficultyDot(this.difficulty);

  @override
  Widget build(BuildContext context) {
    final color = switch (difficulty) {
      'easy'   => AppColors.success,
      'hard'   => AppColors.error,
      _        => AppColors.warning,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(difficulty,
            style: AppTextStyles.caption.copyWith(color: color)),
      ],
    );
  }
}

// ── Explanation card ──────────────────────────────────────────────────────────

class _ExplanationCard extends StatelessWidget {
  final String text;
  const _ExplanationCard({required this.text});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.info.withValues(alpha: 0.08),
          border: Border.all(
              color: AppColors.info.withValues(alpha: 0.2)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.lightbulb_outline_rounded,
                color: AppColors.info, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textPrimary, height: 1.5)),
            ),
          ],
        ),
      );
}
