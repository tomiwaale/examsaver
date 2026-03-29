import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/material_model.dart';
import '../providers/materials_provider.dart';

class MaterialsScreen extends ConsumerStatefulWidget {
  const MaterialsScreen({super.key});

  @override
  ConsumerState<MaterialsScreen> createState() => _MaterialsScreenState();
}

class _MaterialsScreenState extends ConsumerState<MaterialsScreen> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final materialsAsync = ref.watch(materialsProvider);

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Materials', style: AppTextStyles.headingLarge),
                    IconButton(
                      onPressed: () => context.push('/materials/add'),
                      icon: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.add_rounded,
                            color: Colors.white, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v.toLowerCase()),
                  decoration: InputDecoration(
                    hintText: 'Search materials…',
                    prefixIcon: const Icon(Icons.search_rounded,
                        color: AppColors.textMuted),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded,
                                color: AppColors.textMuted),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: AppColors.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
            materialsAsync.when(
              loading: () => const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => SliverFillRemaining(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          color: AppColors.error, size: 40),
                      const SizedBox(height: 12),
                      const Text('Failed to load materials',
                          style: AppTextStyles.labelLarge),
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: () =>
                            ref.read(materialsProvider.notifier).refresh(),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (materials) {
                final filtered = _query.isEmpty
                    ? materials
                    : materials
                        .where((m) =>
                            m.title.toLowerCase().contains(_query) ||
                            (m.fileName?.toLowerCase().contains(_query) ??
                                false))
                        .toList();

                if (filtered.isEmpty) {
                  return SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.folder_open_rounded,
                              color: AppColors.textMuted, size: 48),
                          const SizedBox(height: 12),
                          Text(
                            _query.isEmpty
                                ? 'No materials yet'
                                : 'No results for "$_query"',
                            style: AppTextStyles.labelLarge
                                .copyWith(color: AppColors.textSecondary),
                          ),
                          if (_query.isEmpty) ...[
                            const SizedBox(height: 6),
                            Text('Tap + to upload your first document',
                                style: AppTextStyles.bodySmall
                                    .copyWith(color: AppColors.textMuted)),
                          ],
                        ],
                      ),
                    ),
                  );
                }

                return SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (ctx, i) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _MaterialListItem(
                          material: filtered[i],
                          onTap: () =>
                              context.push('/materials/${filtered[i].id}'),
                        ),
                      ),
                      childCount: filtered.length,
                    ),
                  ),
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),
          ],
        ),
      ),
    );
  }
}

class _MaterialListItem extends StatelessWidget {
  final MaterialModel material;
  final VoidCallback onTap;

  const _MaterialListItem({required this.material, required this.onTap});

  static const _colors = [
    AppColors.primaryLight,
    AppColors.accent,
    AppColors.info,
    AppColors.success,
    AppColors.warning,
    AppColors.error,
  ];

  Color get _color {
    final index = material.id.codeUnits.fold(0, (a, b) => a + b);
    return _colors[index % _colors.length];
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                material.isPdf
                    ? Icons.picture_as_pdf_rounded
                    : material.isImage
                        ? Icons.image_rounded
                        : Icons.sticky_note_2_rounded,
                color: color,
                size: 24,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(material.title, style: AppTextStyles.labelLarge),
                  const SizedBox(height: 3),
                  Text(
                    material.fileExtension.isEmpty
                        ? _statusLabel(material.status)
                        : '${material.fileExtension.toUpperCase()} • ${_statusLabel(material.status)}',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  _StatusBadge(material: material),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.textMuted, size: 20),
          ],
        ),
      ),
    );
  }

  String _statusLabel(String status) => switch (status) {
        'processing' => 'Extracting text…',
        'embedding' => 'Building index…',
        'ready' => 'Ready',
        'error' => 'Processing failed',
        _ => status,
      };
}

class _StatusBadge extends StatelessWidget {
  final MaterialModel material;
  const _StatusBadge({required this.material});

  @override
  Widget build(BuildContext context) {
    if (material.isProcessing) {
      return Row(
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          ),
          const SizedBox(width: 6),
          Text('Processing',
              style: AppTextStyles.labelSmall
                  .copyWith(color: AppColors.textMuted)),
        ],
      );
    }
    if (material.hasError) {
      return _badge('Error', AppColors.error);
    }
    return Row(
      children: [
        _badge('MCQ', AppColors.info),
        const SizedBox(width: 6),
        _badge('Flashcards', AppColors.primary),
        const SizedBox(width: 6),
        _badge('Summary', AppColors.success),
      ],
    );
  }

  Widget _badge(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label,
            style: AppTextStyles.labelSmall.copyWith(color: color)),
      );
}
