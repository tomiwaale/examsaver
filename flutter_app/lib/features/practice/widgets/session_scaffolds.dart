import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';

// ── Stage copy for AI generation waits ───────────────────────────────────────
// Generation is a single opaque request that can run for tens of seconds. The
// upload flow already solved this — it narrates what it is doing while the
// user waits — and these are the same idea for the generate step. The lines
// describe real phases of the backend's work, in order, so the copy stays
// honest rather than decorative.

const kQuestionLoadingStages = <String>[
  'Reading through your material…',
  'Picking out the ideas worth testing…',
  'Writing your questions…',
  'Checking the answers and explanations…',
];

const kFlashcardLoadingStages = <String>[
  'Reading through your material…',
  'Finding the key terms and definitions…',
  'Writing your cards…',
  'Putting the deck in order…',
];

const kSummaryLoadingStages = <String>[
  'Reading through your material…',
  'Working out what actually matters…',
  'Writing your summary…',
];

class SessionLoadingScaffold extends StatefulWidget {
  /// Headline for the wait, e.g. 'Generating questions…'.
  final String message;

  /// Stage copy cycled beneath [message]. Leave empty for short, non-AI waits
  /// (reloading a saved draft), where narrating phases would be a lie.
  final List<String> stages;

  /// Name of the material being worked on, shown so a long wait is visibly
  /// about something the user chose.
  final String? subtitle;

  const SessionLoadingScaffold({
    super.key,
    required this.message,
    this.stages = const [],
    this.subtitle,
  });

  @override
  State<SessionLoadingScaffold> createState() => _SessionLoadingScaffoldState();
}

class _SessionLoadingScaffoldState extends State<SessionLoadingScaffold> {
  /// How long each stage line stays up before the next one takes over.
  static const _stageDuration = Duration(seconds: 5);

  /// When to admit this is slower than normal. Past here the request is still
  /// well inside its timeout, but silence starts reading as "stuck".
  static const _slowThreshold = Duration(seconds: 25);

  static const _tick = Duration(milliseconds: 500);

  Timer? _timer;
  Duration _elapsed = Duration.zero;

  bool get _staged => widget.stages.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_staged) {
      _timer = Timer.periodic(_tick, (_) {
        if (!mounted) return;
        setState(() => _elapsed += _tick);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Asymptotic fill: fast at first, never reaching the end. Generation gives
  /// us no real percentage, so this signals liveness without inventing a
  /// deadline it might miss — the same shape the upload card uses.
  double get _progress =>
      math.min(0.95, 1 - math.exp(-_elapsed.inMilliseconds / 30000));

  String get _stage {
    final index = _elapsed.inMilliseconds ~/ _stageDuration.inMilliseconds;
    return widget.stages[math.min(index, widget.stages.length - 1)];
  }

  bool get _isSlow => _elapsed >= _slowThreshold;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: !_staged
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 20),
                    Text(widget.message, style: AppTextStyles.bodyMedium),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.auto_awesome_rounded,
                          color: AppColors.accent, size: 30),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      widget.message,
                      textAlign: TextAlign.center,
                      style: AppTextStyles.headingSmall,
                    ),
                    if (widget.subtitle != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        widget.subtitle!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textMuted),
                      ),
                    ],
                    const SizedBox(height: 24),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: _progress,
                        minHeight: 7,
                        backgroundColor: AppColors.surfaceVariant,
                        valueColor:
                            const AlwaysStoppedAnimation(AppColors.accent),
                      ),
                    ),
                    const SizedBox(height: 18),
                    // Cross-fade rather than cut, so a stage change reads as
                    // progress instead of a flicker.
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 400),
                      child: Text(
                        _stage,
                        key: ValueKey(_stage),
                        textAlign: TextAlign.center,
                        style: AppTextStyles.bodyMedium
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                    if (_isSlow) ...[
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.schedule_rounded,
                              size: 15, color: AppColors.textMuted),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              'Longer materials take a little more time — '
                              'hang tight.',
                              textAlign: TextAlign.center,
                              style: AppTextStyles.caption
                                  .copyWith(color: AppColors.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class SessionErrorScaffold extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const SessionErrorScaffold(
      {super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: AppColors.error, size: 48),
              const SizedBox(height: 16),
              const Text('Something went wrong',
                  style: AppTextStyles.headingSmall),
              const SizedBox(height: 8),
              Text(message,
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary),
                  textAlign: TextAlign.center),
              const SizedBox(height: 24),
              ExamSaverButton(label: 'Retry', onTap: onRetry),
            ],
          ),
        ),
      ),
    );
  }
}

/// Offered when a quiz has a paused attempt: pick up at the saved question or
/// discard the draft and start clean. Shown before the first question renders
/// so the choice can't race an answer.
class SessionResumeScaffold extends StatelessWidget {
  /// 1-based question number the user would resume at.
  final int resumeQuestion;
  final int totalQuestions;
  final VoidCallback onResume;
  final VoidCallback onStartOver;

  const SessionResumeScaffold({
    super.key,
    required this.resumeQuestion,
    required this.totalQuestions,
    required this.onResume,
    required this.onStartOver,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 72,
                height: 72,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.pause_circle_outline_rounded,
                    size: 40, color: AppColors.primary),
              ),
              const SizedBox(height: 24),
              const Text(
                'Pick up where you left off?',
                textAlign: TextAlign.center,
                style: AppTextStyles.headingMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'You paused this quiz at question $resumeQuestion of '
                '$totalQuestions. Your answers so far are saved.',
                textAlign: TextAlign.center,
                style: AppTextStyles.bodyMedium
                    .copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 32),
              ExamSaverButton(
                label: 'Resume from question $resumeQuestion',
                onTap: onResume,
              ),
              const SizedBox(height: 10),
              ExamSaverButton(
                label: 'Start over',
                variant: ExamSaverButtonVariant.outline,
                onTap: onStartOver,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
