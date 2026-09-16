/// The debrief.
///
/// Everything the session held back arrives here at once: the diagnosis, the
/// teaching points, and — the part that matters — which utterance earned which
/// mark. Withholding them during the clerking was never secrecy; it was not
/// answering the question while it was being asked.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../models/case_models.dart';
import '../providers/case_provider.dart';

class CaseReportScreen extends ConsumerWidget {
  final String sessionId;
  const CaseReportScreen({super.key, required this.sessionId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(caseReportProvider(sessionId));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Your report'),
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => context.go(AppRoutes.caseLibrary),
        ),
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Padding(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: Text(
              friendlyError(e, context: 'cases', action: 'load your report'),
              style: AppTextStyles.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ),
        ),
        data: (report) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _ScoreCard(report: report),
            if (report.cappedByCriticalMiss) ...[
              const SizedBox(height: 12),
              _CriticalMiss(report: report),
            ],
            const SizedBox(height: 12),
            _ByPhase(report: report),
            if (report.earned.isNotEmpty) ...[
              const SizedBox(height: 12),
              _WhatEarnedTheMark(credits: report.earned),
            ],
            if (report.missed.isNotEmpty) ...[
              const SizedBox(height: 12),
              _WhatWasMissed(credits: report.missed),
            ],
            const SizedBox(height: 12),
            _TheCase(report: report),
          ],
        ),
      ),
    );
  }
}

class _ScoreCard extends StatelessWidget {
  final CaseReport report;
  const _ScoreCard({required this.report});

  @override
  Widget build(BuildContext context) {
    final (colour, label) = switch (report.outcome) {
      'distinction' => (AppColors.success, 'Distinction'),
      'pass' => (AppColors.success, 'Pass'),
      'borderline' => (AppColors.warning, 'Borderline'),
      _ => (AppColors.error, 'Fail'),
    };

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(report.percent.toStringAsFixed(1),
              style: AppTextStyles.displayLarge.copyWith(height: 1)),
          const SizedBox(width: 4),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('%',
                style: AppTextStyles.headingSmall
                    .copyWith(color: AppColors.textMuted)),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: colour.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(label,
                style: AppTextStyles.labelMedium.copyWith(color: colour)),
          ),
        ],
      ),
    );
  }
}

/// A critical miss caps the outcome without touching the number, so the
/// percentage and the verdict can disagree. This card is where that is
/// explained, because otherwise it reads as a bug.
class _CriticalMiss extends StatelessWidget {
  final CaseReport report;
  const _CriticalMiss({required this.report});

  @override
  Widget build(BuildContext context) {
    final labels = report.missed
        .where((m) => report.criticalMisses.contains(m.rubricId))
        .map((m) => m.label)
        .toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('A CRITICAL MISS',
              style: AppTextStyles.overline.copyWith(color: AppColors.error)),
          const SizedBox(height: 8),
          Text(
            labels.isEmpty ? report.criticalMisses.join(', ') : labels.join('\n'),
            style: AppTextStyles.labelLarge
                .copyWith(color: AppColors.error, height: 1.4),
          ),
          const SizedBox(height: 8),
          Text(
            'Your score is unchanged — this caps the outcome instead. In finals '
            'this is the omission that fails an otherwise good candidate.',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textPrimary, height: 1.45),
          ),
        ],
      ),
    );
  }
}

/// Per phase, never one figure. "You consistently forget drug history" is worth
/// more to a candidate than a percentage.
class _ByPhase extends StatelessWidget {
  final CaseReport report;
  const _ByPhase({required this.report});

  @override
  Widget build(BuildContext context) {
    final phases = report.phases.values.toList()
      ..sort((a, b) => a.percent.compareTo(b.percent));

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('BY PHASE · WEAKEST FIRST',
              style:
                  AppTextStyles.overline.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: 14),
          for (final p in phases) ...[
            Row(
              children: [
                SizedBox(
                  width: 104,
                  child: Text(p.label,
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textSecondary)),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: (p.percent / 100).clamp(0, 1),
                      minHeight: 6,
                      backgroundColor: AppColors.surfaceVariant,
                      valueColor: AlwaysStoppedAnimation(
                        p.percent >= 70
                            ? AppColors.success
                            : p.percent >= 40
                                ? AppColors.warning
                                : AppColors.error,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 38,
                  child: Text('${p.percent.round()}',
                      textAlign: TextAlign.right,
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textMuted)),
                ),
              ],
            ),
            const SizedBox(height: 9),
          ],
        ],
      ),
    );
  }
}

/// The trust surface. Every credit quotes the utterance that won it, so a
/// student who disagrees can point at the line rather than being told to accept
/// the score — and every dispute is our only real signal about phrasing the
/// recogniser mangles.
class _WhatEarnedTheMark extends StatelessWidget {
  final List<CaseCredit> credits;
  const _WhatEarnedTheMark({required this.credits});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('WHAT EARNED THE MARK',
                style: AppTextStyles.overline
                    .copyWith(color: AppColors.textMuted)),
            const SizedBox(height: 12),
            for (var i = 0; i < credits.length; i++) ...[
              if (i > 0) const Divider(color: AppColors.border, height: 20),
              Text(credits[i].label, style: AppTextStyles.labelLarge),
              if (credits[i].evidence != null) ...[
                const SizedBox(height: 3),
                Text('“${credits[i].evidence}”',
                    style: AppTextStyles.bodySmall.copyWith(
                        color: AppColors.textMuted,
                        fontStyle: FontStyle.italic)),
              ],
            ],
          ],
        ),
      );
}

class _WhatWasMissed extends StatelessWidget {
  final List<CaseCredit> credits;
  const _WhatWasMissed({required this.credits});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('WHAT YOU DID NOT ASK',
                style: AppTextStyles.overline
                    .copyWith(color: AppColors.textMuted)),
            const SizedBox(height: 10),
            for (final c in credits.take(12))
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.remove_rounded,
                        size: 16, color: AppColors.textMuted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(c.label,
                          style: AppTextStyles.bodyMedium.copyWith(
                              color: c.critical
                                  ? AppColors.error
                                  : AppColors.textSecondary)),
                    ),
                  ],
                ),
              ),
            if (credits.length > 12)
              Text('and ${credits.length - 12} more',
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.textMuted)),
          ],
        ),
      );
}

/// The answer, and why it mattered. Released only now.
class _TheCase extends StatelessWidget {
  final CaseReport report;
  const _TheCase({required this.report});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('THE CASE WAS',
                style:
                    AppTextStyles.overline.copyWith(color: AppColors.primary)),
            const SizedBox(height: 6),
            Text(report.diagnosis,
                style: AppTextStyles.headingSmall.copyWith(height: 1.3)),
            if (report.teachingPoints.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final point in report.teachingPoints)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text('· $point',
                      style: AppTextStyles.bodyMedium.copyWith(
                          color: AppColors.textPrimary, height: 1.5)),
                ),
            ],
          ],
        ),
      );
}
