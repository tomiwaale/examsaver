import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../materials/providers/materials_provider.dart';

Future<void> showChallengeEntrySheet({
  required BuildContext context,
  required String opponentId,
  required String opponentName,
}) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ChallengeEntrySheet(
      parentContext: context,
      opponentId: opponentId,
      opponentName: opponentName,
    ),
  );
}

class _ChallengeEntrySheet extends ConsumerWidget {
  final BuildContext parentContext;
  final String opponentId;
  final String opponentName;

  const _ChallengeEntrySheet({
    required this.parentContext,
    required this.opponentId,
    required this.opponentName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materialsAsync = ref.watch(materialsProvider);
    final readyMaterials = materialsAsync.valueOrNull
            ?.where((material) => material.isReady)
            .toList() ??
        const [];

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: AppColors.warning.withValues(alpha: 0.25),
                ),
              ),
              child: Text(
                'ExamSaver Live',
                style: AppTextStyles.labelLarge.copyWith(
                  color: AppColors.warning,
                ),
              ),
            ),
            const SizedBox(height: 18),
            _ChallengeOptionTile(
              icon: Icons.lightbulb_outline_rounded,
              title: 'Any topic',
              subtitle: 'Quiz on anything',
              onTap: () {
                Navigator.of(context).pop();
                parentContext.push(
                  '/challenge/setup'
                  '?opponentId=$opponentId'
                  '&opponentName=${Uri.encodeComponent(opponentName)}',
                );
              },
            ),
            const SizedBox(height: 12),
            _ChallengeOptionTile(
              icon: Icons.description_outlined,
              title: 'From material',
              subtitle: readyMaterials.isEmpty
                  ? 'Pick from your ready materials'
                  : '${readyMaterials.length} ready material${readyMaterials.length == 1 ? '' : 's'}',
              onTap: () async {
                if (readyMaterials.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'You need at least one processed material before using this option.',
                      ),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                  return;
                }

                Navigator.of(context).pop();
                await showModalBottomSheet(
                  context: parentContext,
                  backgroundColor: Colors.transparent,
                  isScrollControlled: true,
                  builder: (_) => _MaterialPickerSheet(
                    parentContext: parentContext,
                    opponentId: opponentId,
                    opponentName: opponentName,
                    materialCount: readyMaterials.length,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _MaterialPickerSheet extends ConsumerWidget {
  final BuildContext parentContext;
  final String opponentId;
  final String opponentName;
  final int materialCount;

  const _MaterialPickerSheet({
    required this.parentContext,
    required this.opponentId,
    required this.opponentName,
    required this.materialCount,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materialsAsync = ref.watch(materialsProvider);

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      child: SafeArea(
        top: false,
        child: materialsAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Could not load materials.',
              style: AppTextStyles.bodyMedium.copyWith(
                color: AppColors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          data: (materials) {
            final readyMaterials =
                materials.where((material) => material.isReady).toList();

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Choose Material',
                  style: AppTextStyles.headingMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '$materialCount ready material${materialCount == 1 ? '' : 's'}',
                  style: AppTextStyles.bodySmall,
                ),
                const SizedBox(height: 18),
                // The list can be long, so it scrolls inside a capped box
                // instead of pushing the sheet past the screen.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.6,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: readyMaterials.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, index) {
                      final material = readyMaterials[index];
                      return _ChallengeOptionTile(
                        icon: Icons.article_outlined,
                        title: material.title,
                        subtitle: 'Create a live quiz from this material',
                        onTap: () {
                          Navigator.of(context).pop();
                          parentContext.push(
                            '/challenge/setup'
                            '?opponentId=$opponentId'
                            '&opponentName=${Uri.encodeComponent(opponentName)}'
                            '&materialId=${material.id}'
                            '&materialTitle=${Uri.encodeComponent(material.title)}',
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ChallengeOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ChallengeOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: AppColors.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.headingSmall,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.bodySmall.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
