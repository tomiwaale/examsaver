import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../providers/study_set_provider.dart';
import '../widgets/explain_sheet.dart';

/// Explanations the user pinned.
///
/// Tapping one reopens the explain sheet, which resolves it from the cache —
/// so revisiting a saved explanation costs nothing and works even after the
/// month's prompts are gone.
class SavedExplanationsScreen extends ConsumerWidget {
  const SavedExplanationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(savedExplanationsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Saved Explanations'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text(
              friendlyError(e,
                  context: 'explanations', action: 'load your explanations'),
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
          ),
        ),
        data: (items) {
          if (items.isEmpty) return const _EmptyState();

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (ctx, i) => _ExplanationCard(
              item: items[i],
              onOpen: () => showExplainSheet(context, concept: items[i].concept),
              onRemove: () => _remove(context, ref, items[i]),
            ),
          );
        },
      ),
    );
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    ConceptExplanation item,
  ) async {
    final id = item.id;
    if (id == null) return;

    // Unsave rather than delete: the row is also the cache entry, and throwing
    // it away would mean paying to regenerate the same answer later.
    try {
      await setExplanationSaved(explanationId: id, saved: false);
      ref.invalidate(savedExplanationsProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Removed from saved'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(friendlyError(e, context: 'explanations', action: 'remove that')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }
}

class _ExplanationCard extends StatelessWidget {
  final ConceptExplanation item;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  const _ExplanationCard({
    required this.item,
    required this.onOpen,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final source = item.sources.isNotEmpty ? item.sources.first.title : null;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.lightbulb_rounded,
                        size: 17, color: AppColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      item.concept,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelLarge,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.bookmark_rounded,
                        size: 20, color: AppColors.primary),
                    tooltip: 'Remove from saved',
                    onPressed: onRemove,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    item.grounded
                        ? Icons.menu_book_rounded
                        : Icons.public_rounded,
                    size: 13,
                    color: item.grounded
                        ? AppColors.success
                        : AppColors.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      item.grounded && source != null
                          ? 'From $source'
                          : 'From general knowledge',
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.bookmark_border_rounded,
                  size: 30, color: AppColors.primary),
            ),
            const SizedBox(height: 16),
            const Text('Nothing saved yet',
                style: AppTextStyles.headingSmall, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              'Explain a concept, then tap Save to keep it here. Saved '
              'explanations reopen instantly and never cost another prompt.',
              textAlign: TextAlign.center,
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
