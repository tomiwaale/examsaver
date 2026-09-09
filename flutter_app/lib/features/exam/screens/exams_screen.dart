import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../materials/providers/materials_provider.dart';
import '../providers/exam_countdown_provider.dart';
import '../providers/exam_readiness_provider.dart';
import '../widgets/readiness_widgets.dart';

/// Every upcoming exam in one place, nearest first, each with how ready the
/// user actually is for it. The home card only ever shows the next one.
class ExamsScreen extends ConsumerWidget {
  const ExamsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exams = ref.watch(examCountdownsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Exam countdown')),
      body: exams.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _ErrorState(
          onRetry: () => ref.invalidate(examCountdownsProvider),
        ),
        data: (list) {
          if (list.isEmpty) return const _EmptyState();
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(allExamReadinessProvider);
              ref.invalidate(examCountdownsProvider);
              await ref.read(examCountdownsProvider.future);
            },
            child: ListView.separated(
              padding: const EdgeInsets.all(20),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 14),
              itemBuilder: (context, i) => _ExamTile(countdown: list[i]),
            ),
          );
        },
      ),
    );
  }
}

class _ExamTile extends ConsumerWidget {
  final ExamCountdown countdown;
  const _ExamTile({required this.countdown});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final urgency = countdown.isToday || countdown.isUrgent
        ? AppColors.error
        : countdown.isSoon
            ? AppColors.warning
            : AppColors.info;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: urgency.withValues(alpha: 0.25)),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            onTap: () => context.push('/materials/${countdown.material.id}'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          countdown.material.title,
                          style: AppTextStyles.headingSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_countdownLabel(countdown)} · ${_formatDate(countdown.examDate)}',
                          style:
                              AppTextStyles.bodySmall.copyWith(color: urgency),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Change exam date',
                    icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                    color: AppColors.textMuted,
                    onPressed: () => _pickDate(context, ref),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: ExamReadinessCard(
              readiness: countdown.readiness,
              daysLeft: countdown.daysLeft,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDate(BuildContext context, WidgetRef ref) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: countdown.examDate.isBefore(now) ? now : countdown.examDate,
      firstDate: now,
      lastDate: now.add(const Duration(days: 730)),
      helpText: 'Select exam date',
    );
    if (picked == null) return;
    await ref
        .read(materialsProvider.notifier)
        .setExamDate(countdown.material.id, picked);
    ref.invalidate(allExamReadinessProvider);
    ref.invalidate(examCountdownsProvider);
  }
}

String _countdownLabel(ExamCountdown c) {
  if (c.isToday) return 'Today';
  if (c.daysLeft == 1) return 'Tomorrow';
  return 'In ${c.daysLeft} days';
}

String _formatDate(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.event_available_rounded,
                size: 44, color: AppColors.textMuted),
            const SizedBox(height: 14),
            const Text('No exams scheduled',
                style: AppTextStyles.headingSmall),
            const SizedBox(height: 6),
            Text(
              'Set an exam date on a material and ExamSaver will count down to '
              'it and track how prepared you are.',
              textAlign: TextAlign.center,
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () => context.go(AppRoutes.materials),
              child: const Text('Pick a material'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final VoidCallback onRetry;
  const _ErrorState({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 40, color: AppColors.textMuted),
            const SizedBox(height: 12),
            Text(
              "Couldn't load your exams.",
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 14),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
