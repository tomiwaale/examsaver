import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../practice/widgets/generate_options_sheet.dart';
import '../../social/widgets/share_bottom_sheet.dart';
import '../models/material_model.dart';
import '../providers/materials_provider.dart';

class MaterialDetailScreen extends ConsumerWidget {
  final String materialId;
  const MaterialDetailScreen({super.key, required this.materialId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materialAsync = ref.watch(materialDetailProvider(materialId));

    return materialAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: const Center(
          child: Text('Failed to load material'),
        ),
      ),
      data: (material) {
        if (material == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Material not found')),
          );
        }
        return _DetailBody(material: material);
      },
    );
  }
}

class _DetailBody extends StatelessWidget {
  final MaterialModel material;
  const _DetailBody({required this.material});

  @override
  Widget build(BuildContext context) {
    final timeAgo = _formatTimeAgo(material.createdAt);
    final typeLabel = material.fileExtension.isEmpty
        ? 'Document'
        : material.fileExtension.toUpperCase();

    return Scaffold(
      appBar: AppBar(
        title: Text(material.title),
        actions: [
          IconButton(
              icon: const Icon(Icons.more_vert_rounded), onPressed: () {}),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 180,
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Center(
                child: Icon(
                  material.isPdf
                      ? Icons.picture_as_pdf_rounded
                      : material.isImage
                          ? Icons.image_rounded
                          : Icons.sticky_note_2_rounded,
                  color: Colors.white,
                  size: 64,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(material.title, style: AppTextStyles.headingLarge),
            const SizedBox(height: 6),
            Row(
              children: [
                Text('$typeLabel • $timeAgo',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary)),
                const SizedBox(width: 10),
                _StatusPill(status: material.status),
              ],
            ),
            const SizedBox(height: 24),

            if (material.isProcessing) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Text('AI is processing your document…'),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],

            if (material.hasError) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: AppColors.error.withValues(alpha: 0.3)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.error_outline_rounded,
                        color: AppColors.error, size: 20),
                    SizedBox(width: 10),
                    Expanded(
                        child: Text(
                            'Processing failed. Try uploading the file again.')),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],

            if (material.isReady) ...[
              const Text('Study Tools', style: AppTextStyles.headingMedium),
              const SizedBox(height: 14),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 1.4,
                children: [
                  _StudyTool(
                    icon: Icons.quiz_rounded,
                    label: 'MCQs',
                    color: AppColors.info,
                    onTap: () async {
                      final params = await showGenerateOptionsSheet(
                        context: context,
                        type: StudySetType.mcq,
                        materialId: material.id,
                      );
                      if (params != null && context.mounted) {
                        context.push('/practice/mcq/${material.id}', extra: params);
                      }
                    },
                    onShare: () => _share(context, material, 'mcq'),
                  ),
                  _StudyTool(
                    icon: Icons.style_rounded,
                    label: 'Flashcards',
                    color: AppColors.primary,
                    onTap: () async {
                      final params = await showGenerateOptionsSheet(
                        context: context,
                        type: StudySetType.flashcard,
                        materialId: material.id,
                      );
                      if (params != null && context.mounted) {
                        context.push('/practice/flashcards/${material.id}', extra: params);
                      }
                    },
                    onShare: () => _share(context, material, 'flashcard'),
                  ),
                  _StudyTool(
                    icon: Icons.edit_note_rounded,
                    label: 'Fill in Blank',
                    color: AppColors.warning,
                    onTap: () async {
                      final params = await showGenerateOptionsSheet(
                        context: context,
                        type: StudySetType.fillBlank,
                        materialId: material.id,
                      );
                      if (params != null && context.mounted) {
                        context.push('/practice/fill-blank/${material.id}', extra: params);
                      }
                    },
                    onShare: () => _share(context, material, 'fill_blank'),
                  ),
                  _StudyTool(
                    icon: Icons.summarize_rounded,
                    label: 'Summary',
                    color: AppColors.success,
                    onTap: () {},
                    onShare: () => _share(context, material, 'summary'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              GestureDetector(
                onTap: () => context.push('/chat/${material.id}'),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.chat_bubble_rounded,
                          color: Colors.white, size: 28),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Chat with this document',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600)),
                            SizedBox(height: 3),
                            Text('Ask questions directly from your notes.',
                                style: TextStyle(
                                    color: Colors.white70, fontSize: 12)),
                          ],
                        ),
                      ),
                      Icon(Icons.arrow_forward_ios_rounded,
                          color: Colors.white70, size: 16),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _share(
      BuildContext context, MaterialModel material, String setType) async {
    // Look up the stable study_set_id from Supabase
    final dbType = setType == 'summary' ? 'flashcard' : setType;
    final rows = await Supabase.instance.client
        .from('study_sets')
        .select('id')
        .eq('material_id', material.id)
        .eq('type', dbType)
        .maybeSingle();

    if (rows == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Generate this study set first before sharing.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    if (context.mounted) {
      await showShareBottomSheet(
        context: context,
        studySetId: rows['id'] as String,
        setType: setType,
        materialTitle: material.title,
      );
    }
  }

  String _formatTimeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class _StatusPill extends StatelessWidget {
  final String status;
  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'ready' => ('Ready', AppColors.success),
      'processing' => ('Processing', AppColors.warning),
      'embedding' => ('Indexing', AppColors.info),
      'error' => ('Error', AppColors.error),
      _ => (status, AppColors.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label,
          style: AppTextStyles.labelSmall.copyWith(color: color)),
    );
  }
}

class _StudyTool extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback onShare;

  const _StudyTool({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    required this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 26),
                const Spacer(),
                GestureDetector(
                  onTap: onShare,
                  child: Icon(Icons.share_rounded,
                      color: color.withValues(alpha: 0.6), size: 18),
                ),
              ],
            ),
            const Spacer(),
            Text(label,
                style: AppTextStyles.labelLarge.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}
