/// Choosing a case.
///
/// The chips are STEPS, not filters. A flat grid with filter chips works at two
/// hundred cases on a desktop; on a phone with a library of twenty the useful
/// question is not "which of these" but "what am I revising tonight". So the
/// student narrows by department, then by what they are sitting, and the list is
/// whatever is left. Both choices persist for the session, so a returning
/// student lands on their own subset.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../billing/providers/subscription_provider.dart';
import '../models/case_models.dart';
import '../providers/case_provider.dart';

class CaseLibraryScreen extends ConsumerStatefulWidget {
  const CaseLibraryScreen({super.key});

  @override
  ConsumerState<CaseLibraryScreen> createState() => _CaseLibraryScreenState();
}

class _CaseLibraryScreenState extends ConsumerState<CaseLibraryScreen> {
  String? _department;
  String? _examTarget;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(caseLibraryProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Clinical cases'),
        actions: const [_QuotaPill(), SizedBox(width: 12)],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _ErrorState(
          message: friendlyError(e,
              context: 'cases', action: 'load the case library'),
          onRetry: () => ref.invalidate(caseLibraryProvider),
        ),
        data: (cases) => cases.isEmpty
            ? const _EmptyLibrary()
            : _Chooser(
                cases: cases,
                department: _department,
                examTarget: _examTarget,
                onDepartment: (d) => setState(
                    () => _department = _department == d ? null : d),
                onExamTarget: (t) => setState(
                    () => _examTarget = _examTarget == t ? null : t),
              ),
      ),
    );
  }
}

// ── The three steps ──────────────────────────────────────────────────────────

class _Chooser extends StatelessWidget {
  final List<CaseSummary> cases;
  final String? department;
  final String? examTarget;
  final ValueChanged<String> onDepartment;
  final ValueChanged<String> onExamTarget;

  const _Chooser({
    required this.cases,
    required this.department,
    required this.examTarget,
    required this.onDepartment,
    required this.onExamTarget,
  });

  @override
  Widget build(BuildContext context) {
    // Counts come from the whole library, not the filtered set, so a step never
    // hides how much sits behind the option you did not pick.
    final byDepartment = <String, int>{};
    final byExam = <String, int>{};
    for (final c in cases) {
      byDepartment.update(c.department, (n) => n + 1, ifAbsent: () => 1);
      byExam.update(c.examTarget, (n) => n + 1, ifAbsent: () => 1);
    }

    final shown = cases
        .where((c) =>
            (department == null || c.department == department) &&
            (examTarget == null || c.examTarget == examTarget))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        const _StepLabel('Step 1 · Department'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in byDepartment.entries)
              _Chip(
                label:
                    '${entry.key[0].toUpperCase()}${entry.key.substring(1)} · ${entry.value}',
                selected: department == entry.key,
                onTap: () => onDepartment(entry.key),
              ),
          ],
        ),
        const SizedBox(height: 20),
        const _StepLabel('Step 2 · Preparing for'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in byExam.entries)
              _Chip(
                label: _examLabel(entry.key),
                selected: examTarget == entry.key,
                onTap: () => onExamTarget(entry.key),
              ),
          ],
        ),
        const SizedBox(height: 20),
        _StepLabel(shown.length == 1
            ? 'Step 3 · 1 case matches'
            : 'Step 3 · ${shown.length} cases match'),
        const SizedBox(height: 8),
        if (shown.isEmpty)
          const _NoMatch()
        else
          for (final c in shown) ...[
            _CaseCard(summary: c),
            const SizedBox(height: 10),
          ],
      ],
    );
  }

  static String _examLabel(String target) => switch (target) {
        'wacs_primaries' => 'WACS primaries',
        'osce' => 'OSCE station',
        _ => 'MB;BS finals',
      };
}

class _StepLabel extends StatelessWidget {
  final String text;
  const _StepLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        style: AppTextStyles.overline.copyWith(color: AppColors.textMuted),
      );
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _Chip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : AppColors.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: selected ? AppColors.primary : AppColors.border),
          ),
          child: Text(
            label,
            style: AppTextStyles.labelMedium.copyWith(
              color: selected ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      );
}

// ── A case ───────────────────────────────────────────────────────────────────

class _CaseCard extends StatelessWidget {
  final CaseSummary summary;
  const _CaseCard({required this.summary});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => context.push(
        AppRoutes.caseBrief.replaceFirst(':caseId', summary.id),
        extra: summary,
      ),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(summary.title,
                style: AppTextStyles.headingSmall.copyWith(height: 1.3)),
            const SizedBox(height: 8),
            // What actually decides the choice: how much is on the table, and
            // roughly how long it will take.
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                _Meta(summary.difficulty),
                _Meta('${summary.rubricItems} marks'),
                _Meta('~${summary.estimatedMinutes} min'),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _Tag(
                  summary.departmentLabel,
                  color: summary.department == 'surgery'
                      ? AppColors.primary
                      : AppColors.success,
                ),
                const SizedBox(width: 6),
                _Tag(summary.examLabel, color: AppColors.textMuted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  final String text;
  const _Meta(this.text);
  @override
  Widget build(BuildContext context) => Text(text,
      style: AppTextStyles.caption.copyWith(color: AppColors.textMuted));
}

class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  const _Tag(this.text, {required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            style: AppTextStyles.overline.copyWith(color: color)),
      );
}

// ── The quota, in the app bar ────────────────────────────────────────────────

/// Deliberately here and not on the brief screen. A case costs one of a
/// monthly allowance; finding that out after you have chosen one is how you
/// make someone feel tricked.
class _QuotaPill extends ConsumerWidget {
  const _QuotaPill();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final limits = ref.watch(planLimitsProvider);
    final usage = ref.watch(usageProvider);
    final cap = limits.clinicalCasesPerMonth;
    if (cap < 0) return const SizedBox.shrink();

    final left = (cap - usage.clinicalCasesUsed).clamp(0, cap);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: left == 0
            ? AppColors.error.withValues(alpha: 0.12)
            : AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        left == 0 ? 'None left' : '$left of $cap left',
        style: AppTextStyles.overline.copyWith(
          color: left == 0 ? AppColors.error : AppColors.primary,
        ),
      ),
    );
  }
}

// ── Empty and error states ───────────────────────────────────────────────────

/// The normal state until a doctor signs a case off — the publish gate refuses
/// unreviewed content, so an empty library means review is pending, not broken.
class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.medical_information_outlined,
                size: 44, color: AppColors.textMuted),
            const SizedBox(height: 16),
            const Text('No cases yet',
                style: AppTextStyles.headingSmall, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              'Cases are written and then reviewed by a doctor before they '
              'appear here. The first ones are on their way.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
}

class _NoMatch extends StatelessWidget {
  const _NoMatch();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          'Nothing matches both steps. Tap a chip again to widen the search.',
          style:
              AppTextStyles.bodyMedium.copyWith(color: AppColors.textSecondary),
        ),
      );
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(message,
                style: AppTextStyles.bodyMedium, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      );
}
