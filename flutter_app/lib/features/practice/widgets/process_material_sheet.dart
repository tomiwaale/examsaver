import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../providers/study_set_provider.dart';
import 'generate_options_sheet.dart';

Future<void> showProcessMaterialSheet({
  required BuildContext context,
  required String materialId,
  required String materialTitle,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _ProcessMaterialSheet(
      parentContext: context,
      materialId: materialId,
      materialTitle: materialTitle,
    ),
  );
}

class _ProcessMaterialSheet extends StatelessWidget {
  final BuildContext parentContext;
  final String materialId;
  final String materialTitle;

  const _ProcessMaterialSheet({
    required this.parentContext,
    required this.materialId,
    required this.materialTitle,
  });

  Future<void> _openGenerator(
    BuildContext sheetContext,
    StudySetType type,
  ) async {
    Navigator.of(sheetContext).pop();
    await Future<void>.delayed(Duration.zero);

    if (!parentContext.mounted) return;

    if (type == StudySetType.summary) {
      parentContext.push(
        '/practice/summary/$materialId',
        extra: GenerateParams(
          materialId: materialId,
          materialTitle: materialTitle,
        ),
      );
      return;
    }

    final params = await showGenerateOptionsSheet(
      context: parentContext,
      type: type,
      materialId: materialId,
    );
    if (params == null || !parentContext.mounted) return;

    final enrichedParams = params.copyWith(materialTitle: materialTitle);
    final route = switch (type) {
      StudySetType.mcq => '/practice/mcq/$materialId',
      StudySetType.flashcard => '/practice/flashcards/$materialId',
      StudySetType.fillBlank => '/practice/fill-blank/$materialId',
      StudySetType.summary => '/practice/summary/$materialId',
    };
    parentContext.push(route, extra: enrichedParams);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        24 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text('How should we process this material?',
              style: AppTextStyles.headingMedium),
          const SizedBox(height: 6),
          Text(
            materialTitle,
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 20),
          _ProcessOption(
            icon: Icons.quiz_rounded,
            title: 'Generate MCQs',
            subtitle: 'Choose the number of quiz questions and difficulty.',
            color: AppColors.info,
            onTap: () => _openGenerator(context, StudySetType.mcq),
          ),
          const SizedBox(height: 12),
          _ProcessOption(
            icon: Icons.style_rounded,
            title: 'Create Flashcards',
            subtitle: 'Pick how many flashcards you want to study.',
            color: AppColors.primary,
            onTap: () => _openGenerator(context, StudySetType.flashcard),
          ),
          const SizedBox(height: 12),
          _ProcessOption(
            icon: Icons.edit_note_rounded,
            title: 'Build Fill-in-the-Blanks',
            subtitle: 'Turn the document into active recall prompts.',
            color: AppColors.warning,
            onTap: () => _openGenerator(context, StudySetType.fillBlank),
          ),
          const SizedBox(height: 12),
          _ProcessOption(
            icon: Icons.summarize_rounded,
            title: 'Generate Summary',
            subtitle: 'Create a saved summary you can revisit or share later.',
            color: AppColors.success,
            onTap: () => _openGenerator(context, StudySetType.summary),
          ),
        ],
      ),
    );
  }
}

class _ProcessOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  const _ProcessOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.18)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTextStyles.labelLarge),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}
