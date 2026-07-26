import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../social/widgets/share_bottom_sheet.dart';
import '../providers/study_set_provider.dart';
import '../widgets/session_scaffolds.dart';

class SummaryScreen extends ConsumerWidget {
  final GenerateParams params;

  const SummaryScreen({super.key, required this.params});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaryAsync = ref.watch(summaryProvider(params));

    return summaryAsync.when(
      loading: () =>
          const SessionLoadingScaffold(message: 'Generating summary…'),
      error: (e, _) => SessionErrorScaffold(
        message: e is UpgradeRequiredException
            ? e.message
            : friendlyError(e,
                context: 'summary', action: 'generate the summary'),
        onRetry: () => ref.invalidate(summaryProvider(params)),
      ),
      data: (summary) => _SummaryBody(
        params: params,
        summary: summary,
      ),
    );
  }
}

class _SummaryBody extends ConsumerWidget {
  final GenerateParams params;
  final SummaryContent summary;

  const _SummaryBody({
    required this.params,
    required this.summary,
  });

  Future<void> _share(BuildContext context, WidgetRef ref) async {
    final studySetId = summary.studySetId;
    final materialTitle = params.materialTitle;
    if (studySetId == null || materialTitle == null || materialTitle.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This summary cannot be shared yet.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (!await UpgradeGuard.checkShare(context, ref) || !context.mounted) {
      return;
    }

    await showShareBottomSheet(
      context: context,
      studySetId: studySetId,
      setType: 'summary',
      materialTitle: materialTitle,
      materialId: params.materialId,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materialTitle = params.materialTitle ?? 'Summary';
    final canShare = summary.studySetId != null &&
        params.materialTitle != null &&
        params.materialTitle!.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        title: const Text('Summary'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      materialTitle,
                      style: AppTextStyles.headingSmall
                          .copyWith(color: Colors.white),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Saved automatically so you can revisit or share it later.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    summary.content,
                    style: AppTextStyles.bodyMedium.copyWith(height: 1.7),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                children: [
                  if (canShare) ...[
                    ExamSaverButton(
                      label: 'Share Summary',
                      icon: Icons.share_rounded,
                      onTap: () => _share(context, ref),
                    ),
                    const SizedBox(height: 12),
                  ],
                  ExamSaverButton(
                    label: 'Done',
                    variant: ExamSaverButtonVariant.outline,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
