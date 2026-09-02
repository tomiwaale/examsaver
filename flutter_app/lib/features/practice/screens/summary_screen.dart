import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/markdown_content.dart';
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
          SessionLoadingScaffold(
            message: 'Generating summary…',
            stages: kSummaryLoadingStages,
            subtitle: params.materialTitle,
          ),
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
        actions: [
          if (canShare)
            IconButton(
              icon: const Icon(Icons.share_rounded),
              color: AppColors.primary,
              tooltip: 'Share summary',
              onPressed: () => _share(context, ref),
            ),
          IconButton(
            icon: const Icon(Icons.check_circle_rounded),
            color: AppColors.primary,
            tooltip: 'Done',
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.auto_stories_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          materialTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.headingSmall,
                        ),
                        const Text(
                          'Summary · saved automatically',
                          style: AppTextStyles.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 24),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: MarkdownContent(summary.content),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
