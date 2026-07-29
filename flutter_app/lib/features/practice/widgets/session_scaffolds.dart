import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';

class SessionLoadingScaffold extends StatelessWidget {
  final String message;
  const SessionLoadingScaffold({super.key, required this.message});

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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 20),
            Text(message, style: AppTextStyles.bodyMedium),
          ],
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
