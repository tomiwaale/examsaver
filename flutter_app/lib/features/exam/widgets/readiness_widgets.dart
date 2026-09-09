import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/exam_readiness.dart';

/// One colour scale for readiness everywhere it appears, so the ring on the
/// home card and the bars on the detail screen can never disagree.
Color readinessColor(ReadinessBand band) => switch (band) {
      ReadinessBand.notStarted => AppColors.textMuted,
      ReadinessBand.atRisk => AppColors.error,
      ReadinessBand.gettingThere => AppColors.warning,
      ReadinessBand.almostReady => AppColors.info,
      ReadinessBand.examReady => AppColors.success,
    };

/// Circular readiness gauge with the percentage in the middle.
class ReadinessRing extends StatelessWidget {
  final ExamReadiness readiness;
  final double size;

  const ReadinessRing({super.key, required this.readiness, this.size = 72});

  @override
  Widget build(BuildContext context) {
    final color = readinessColor(readiness.band);
    final started = readiness.hasStarted && readiness.hasQuestions;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: size,
            height: size,
            child: CircularProgressIndicator(
              value: started ? readiness.readinessPct / 100 : 1,
              strokeWidth: size * 0.085,
              backgroundColor: AppColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation(
                started ? color : AppColors.surfaceVariant,
              ),
              strokeCap: StrokeCap.round,
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                started ? '${readiness.readinessPct}' : '—',
                style: AppTextStyles.headingSmall.copyWith(
                  color: started ? color : AppColors.textMuted,
                  fontSize: size * 0.30,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                ),
              ),
              Text(
                'READY',
                style: AppTextStyles.caption.copyWith(
                  color: started ? color : AppColors.textMuted,
                  fontSize: size * 0.12,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One weighted component of the readiness score, with the plain-English
/// reason it is being measured.
class ReadinessBar extends StatelessWidget {
  final String label;
  final String hint;

  /// Null renders as "not measured" rather than as zero — the distinction
  /// matters for accuracy, which is absent for flashcard-only users.
  final int? value;

  const ReadinessBar({
    super.key,
    required this.label,
    required this.hint,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final pct = value;
    final color = pct == null
        ? AppColors.textMuted
        : pct >= 80
            ? AppColors.success
            : pct >= 50
                ? AppColors.warning
                : AppColors.error;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: AppTextStyles.labelSmall),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  hint,
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.textMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                pct == null ? 'No quizzes yet' : '$pct%',
                style: AppTextStyles.labelSmall.copyWith(color: color),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (pct ?? 0) / 100,
              minHeight: 5,
              backgroundColor: AppColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full readiness breakdown: the composite score, what it is made of, and the
/// one thing to do next. Shared by the material detail screen and the exams
/// hub so both always explain the number the same way.
class ExamReadinessCard extends StatelessWidget {
  final ExamReadiness readiness;

  /// Days until the exam, or null when the material has no exam date — the
  /// score still means something, only the pacing line drops out.
  final int? daysLeft;

  const ExamReadinessCard({
    super.key,
    required this.readiness,
    this.daysLeft,
  });

  @override
  Widget build(BuildContext context) {
    final color = readinessColor(readiness.band);
    final days = daysLeft;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.checklist_rounded,
                  size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              const Text('Exam readiness', style: AppTextStyles.labelMedium),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  readiness.bandLabel,
                  style: AppTextStyles.labelSmall.copyWith(color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              ReadinessRing(readiness: readiness, size: 76),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      readiness.hasQuestions
                          ? '${readiness.masteredItems} of ${readiness.totalItems} items mastered'
                          : 'No questions generated yet',
                      style: AppTextStyles.bodyMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      days == null
                          ? readiness.nextAction(0)
                          : readiness.nextAction(days),
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textSecondary),
                    ),
                    if (days != null && readiness.hasStarted) ...[
                      const SizedBox(height: 6),
                      _PaceChip(
                        onTrack: readiness.isOnTrack(days),
                        practiced7d: readiness.practiced7d,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (readiness.hasQuestions) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, color: AppColors.divider),
            const SizedBox(height: 14),
            ReadinessBar(
              label: 'Coverage',
              hint: 'questions seen at least once',
              value: readiness.coveragePct,
            ),
            ReadinessBar(
              label: 'Mastery',
              hint: 'answered right 2× in a row',
              value: readiness.masteryPct,
            ),
            ReadinessBar(
              label: 'Retention',
              hint: readiness.dueItems > 0
                  ? '${readiness.dueItems} due for review'
                  : 'nothing has gone stale',
              value: readiness.retentionPct,
            ),
            ReadinessBar(
              label: 'Accuracy',
              hint: 'mean of your last 5 quizzes',
              value: readiness.accuracyPct,
            ),
          ],
        ],
      ),
    );
  }
}

class _PaceChip extends StatelessWidget {
  final bool onTrack;
  final int practiced7d;

  const _PaceChip({required this.onTrack, required this.practiced7d});

  @override
  Widget build(BuildContext context) {
    final color = onTrack ? AppColors.success : AppColors.warning;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          onTrack ? Icons.trending_up_rounded : Icons.trending_down_rounded,
          size: 13,
          color: color,
        ),
        const SizedBox(width: 4),
        Text(
          onTrack
              ? 'On track — $practiced7d items this week'
              : 'Behind pace — $practiced7d items this week',
          style: AppTextStyles.caption.copyWith(color: color),
        ),
      ],
    );
  }
}
