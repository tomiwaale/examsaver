import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/offline/offline_access.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../practice/services/library_sync.dart';
import '../../practice/providers/saved_quizzes_provider.dart';
import '../../practice/providers/study_set_provider.dart';
import '../../practice/widgets/generate_options_sheet.dart';
import '../../practice/widgets/saved_quiz_card.dart';
import '../../practice/widgets/process_material_sheet.dart';
import '../../social/widgets/share_bottom_sheet.dart';
import '../../exam/providers/exam_countdown_provider.dart';
import '../../exam/providers/exam_readiness_provider.dart';
import '../../exam/widgets/readiness_widgets.dart';
import '../models/material_model.dart';
import '../providers/mastery_provider.dart';
import '../providers/material_delete_provider.dart';
import '../providers/materials_provider.dart';
import '../utils/material_visuals.dart';

class MaterialDetailScreen extends ConsumerWidget {
  final String materialId;
  final bool promptProcessOnLoad;

  const MaterialDetailScreen({
    super.key,
    required this.materialId,
    this.promptProcessOnLoad = false,
  });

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
        return _DetailBody(
          material: material,
          promptProcessOnLoad: promptProcessOnLoad,
        );
      },
    );
  }
}

class _DetailBody extends ConsumerStatefulWidget {
  final MaterialModel material;
  final bool promptProcessOnLoad;

  const _DetailBody({
    required this.material,
    required this.promptProcessOnLoad,
  });

  @override
  ConsumerState<_DetailBody> createState() => _DetailBodyState();
}

class _DetailBodyState extends ConsumerState<_DetailBody> {
  bool _didPrompt = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybePromptProcessingFlow();
  }

  void _maybePromptProcessingFlow() {
    if (_didPrompt ||
        !widget.promptProcessOnLoad ||
        !widget.material.isReady ||
        !mounted) {
      return;
    }
    _didPrompt = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showProcessMaterialSheet(
        context: context,
        materialId: widget.material.id,
        materialTitle: widget.material.title,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final material = widget.material;
    final timeAgo = _formatTimeAgo(material.createdAt);
    final typeLabel = material.fileExtension.isEmpty
        ? 'Document'
        : material.fileExtension.toUpperCase();
    final isDeleting = ref.watch(materialDeleteProvider) == material.id;
    final masteryAsync = ref.watch(materialMasteryProvider(material.id));
    final weakTopics =
        ref.watch(weakTopicsProvider(material.id)).valueOrNull ?? [];
    // Which sets already exist, so the sheet can offer the generated content
    // rather than silently regenerating over it — the same signal the Practice
    // tab uses, read from the same provider.
    final setStatus =
        ref.watch(studySetStatusProvider(material.id)).valueOrNull ??
            const StudySetStatus();

    return Scaffold(
      appBar: AppBar(
        title: Text(material.title),
        actions: [
          IconButton(
            icon: isDeleting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_outline_rounded),
            onPressed: isDeleting ? null : () => _confirmDelete(context, ref),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Was a fixed primaryGradient, which made every material's detail
            // screen look identical and threw away the per-material colour the
            // lists already establish. Matching the tile's accent is also what
            // makes the Hero flight read as one object growing.
            Hero(
              tag: materialHeroTag(material),
              child: Container(
                height: 180,
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: materialBannerGradient(material),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  child: Icon(materialIcon(material),
                      color: Colors.white, size: 64),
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
            const SizedBox(height: 12),
            _ExamDateRow(material: material),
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
                  border:
                      Border.all(color: AppColors.error.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        color: AppColors.error, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(material.displayErrorMessage),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (material.isReady) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => showProcessMaterialSheet(
                    context: context,
                    materialId: material.id,
                    materialTitle: material.title,
                  ),
                  icon: const Icon(Icons.auto_awesome_rounded,
                      color: Colors.white),
                  label: const Text(
                    'Process This Material',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.tune_rounded,
                        color: AppColors.primary, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Nothing is auto-generated after upload. Pick the exact format you want, choose the count, and ExamSaver will save it for you.',
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (material.examDate != null) ...[
                _ExamReadinessSection(material: material),
                const SizedBox(height: 10),
              ],
              _MasteryCard(masteryAsync: masteryAsync),
              if (weakTopics.isNotEmpty) ...[
                const SizedBox(height: 10),
                _WeakTopicsCard(topics: weakTopics),
              ],
              if (material.rawText != null && material.rawText!.isNotEmpty) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () => _showExtractedText(context, material.rawText!),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.subject_rounded,
                            color: AppColors.textSecondary, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'View extracted text',
                            style: AppTextStyles.bodySmall
                                .copyWith(color: AppColors.textSecondary),
                          ),
                        ),
                        Text(
                          '${_wordCount(material.rawText!)} words',
                          style: AppTextStyles.caption
                              .copyWith(color: AppColors.textMuted),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.chevron_right_rounded,
                            color: AppColors.textMuted, size: 18),
                      ],
                    ),
                  ),
                ),
                _KeepOfflineTile(materialId: material.id),
              ],
              const SizedBox(height: 24),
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
                    onTap: () => _openStudyTool(
                      context,
                      material,
                      StudySetType.mcq,
                      hasExisting: setStatus.hasMcq,
                    ),
                    onShare: () => _share(context, material, 'mcq'),
                  ),
                  _StudyTool(
                    icon: Icons.style_rounded,
                    label: 'Flashcards',
                    color: AppColors.primary,
                    onTap: () => _openStudyTool(
                      context,
                      material,
                      StudySetType.flashcard,
                      hasExisting: setStatus.hasFlashcards,
                    ),
                    onShare: () => _share(context, material, 'flashcard'),
                  ),
                  _StudyTool(
                    icon: Icons.edit_note_rounded,
                    label: 'Fill in Blank',
                    color: AppColors.warning,
                    onTap: () => _openStudyTool(
                      context,
                      material,
                      StudySetType.fillBlank,
                      hasExisting: setStatus.hasFillBlank,
                    ),
                    onShare: () => _share(context, material, 'fill_blank'),
                  ),
                  _StudyTool(
                    icon: Icons.summarize_rounded,
                    label: 'Summary',
                    color: AppColors.success,
                    onTap: () => context.push(
                      '/practice/summary/${material.id}',
                      extra: GenerateParams(
                        materialId: material.id,
                        materialTitle: material.title,
                      ),
                    ),
                    onShare: () => _share(context, material, 'summary'),
                  ),
                ],
              ),
              _SavedQuizzesSection(materialId: material.id),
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

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final material = widget.material;
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Delete material?'),
            content: Text(
              'This will permanently remove "${material.title}" and its study data.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text(
                  'Delete',
                  style: TextStyle(color: AppColors.error),
                ),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed || !context.mounted) return;

    try {
      await ref
          .read(materialDeleteProvider.notifier)
          .deleteMaterial(material.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('"${material.title}" deleted.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      context.pop();
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  /// Open the options sheet for one study tool, then navigate with whatever
  /// it returns. Shared with the Practice tab, so a given material and mode
  /// offers the same choices from either side of the app.
  Future<void> _openStudyTool(
    BuildContext context,
    MaterialModel material,
    StudySetType type, {
    required bool hasExisting,
  }) async {
    final params = await showGenerateOptionsSheet(
      context: context,
      type: type,
      materialId: material.id,
      materialTitle: material.title,
      hasExisting: hasExisting,
    );
    if (params == null || !context.mounted) return;
    context.push('/practice/${type.routeSegment}/${material.id}',
        extra: params);
  }

  Future<void> _share(
      BuildContext context, MaterialModel material, String setType) async {
    if (!await UpgradeGuard.checkShare(context, ref) || !context.mounted) {
      return;
    }

    // Newest set wins — a material can hold many saved quizzes of one type.
    final setRows = await Supabase.instance.client
        .from('study_sets')
        .select('id')
        .eq('material_id', material.id)
        .eq('type', setType)
        .order('created_at', ascending: false)
        .limit(1);

    final rows = (setRows as List).isEmpty
        ? null
        : Map<String, dynamic>.from((setRows).first as Map);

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
        materialId: material.id,
      );
    }
  }

  void _showExtractedText(BuildContext context, String text) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ExtractedTextSheet(text: text),
    );
  }

  int _wordCount(String text) =>
      text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

  String _formatTimeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

// ── Saved quizzes for this material ───────────────────────────────────────────

/// Every quiz generated from this material, so the user can redo any of them
/// instead of paying for a fresh generation. Renders nothing until at least
/// one quiz exists.
class _SavedQuizzesSection extends ConsumerWidget {
  final String materialId;
  const _SavedQuizzesSection({required this.materialId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quizzes =
        ref.watch(materialSavedQuizzesProvider(materialId)).valueOrNull;
    if (quizzes == null || quizzes.isEmpty) return const SizedBox.shrink();

    // Keep the page short — the library screen holds the full list.
    const maxShown = 3;
    final shown = quizzes.take(maxShown).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(
              child: Text('Saved Quizzes', style: AppTextStyles.headingMedium),
            ),
            if (quizzes.length > maxShown)
              TextButton(
                onPressed: () => context.push(AppRoutes.savedQuizzes),
                child: Text('See all ${quizzes.length}',
                    style: AppTextStyles.labelSmall
                        .copyWith(color: AppColors.primary)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Redo any quiz you generated from this material.',
          style:
              AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 14),
        for (final quiz in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SavedQuizCard(quiz: quiz, showMaterialName: false),
          ),
      ],
    );
  }
}

class _ExamDateRow extends ConsumerWidget {
  final MaterialModel material;
  const _ExamDateRow({required this.material});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final examDate = material.examDate;

    if (examDate != null) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final examDay = DateTime(examDate.year, examDate.month, examDate.day);
      final daysLeft = examDay.difference(today).inDays;

      final Color chipColor;
      final String label;
      if (daysLeft < 0) {
        chipColor = AppColors.textMuted;
        label = 'Exam passed';
      } else if (daysLeft == 0) {
        chipColor = AppColors.error;
        label = 'Exam Today!';
      } else if (daysLeft <= 3) {
        chipColor = AppColors.error;
        label = 'Exam in $daysLeft ${daysLeft == 1 ? 'day' : 'days'}';
      } else if (daysLeft <= 7) {
        chipColor = AppColors.warning;
        label = 'Exam in $daysLeft days';
      } else {
        chipColor = AppColors.info;
        label = 'Exam in $daysLeft days';
      }

      return Row(
        children: [
          GestureDetector(
            onTap: () => _pickDate(context, ref, examDate),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: chipColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: chipColor.withValues(alpha: 0.25)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.event_rounded, size: 13, color: chipColor),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: AppTextStyles.labelSmall.copyWith(color: chipColor),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => _clearDate(ref),
            child: const Icon(Icons.close_rounded,
                size: 15, color: AppColors.textMuted),
          ),
        ],
      );
    }

    return GestureDetector(
      onTap: () => _pickDate(context, ref, null),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.event_outlined,
              size: 14, color: AppColors.textMuted),
          const SizedBox(width: 5),
          Text(
            'Set exam date',
            style:
                AppTextStyles.labelSmall.copyWith(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDate(
      BuildContext context, WidgetRef ref, DateTime? current) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 730)),
      helpText: 'Select exam date',
    );
    if (picked == null) return;
    await ref.read(materialsProvider.notifier).setExamDate(material.id, picked);
    ref.invalidate(materialDetailProvider(material.id));
    ref.invalidate(examCountdownsProvider);
    ref.invalidate(allExamReadinessProvider);
    ref.invalidate(examReadinessProvider(material.id));
  }

  Future<void> _clearDate(WidgetRef ref) async {
    await ref.read(materialsProvider.notifier).clearExamDate(material.id);
    ref.invalidate(materialDetailProvider(material.id));
    ref.invalidate(examCountdownsProvider);
    ref.invalidate(allExamReadinessProvider);
    ref.invalidate(examReadinessProvider(material.id));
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
      child:
          Text(label, style: AppTextStyles.labelSmall.copyWith(color: color)),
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
            Text(label, style: AppTextStyles.labelLarge.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}

/// Readiness only appears once an exam date exists — without one there is no
/// deadline to be ready *for*, and the number would just be mastery again.
class _ExamReadinessSection extends ConsumerWidget {
  final MaterialModel material;
  const _ExamReadinessSection({required this.material});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(examReadinessProvider(material.id));
    final readiness = async.valueOrNull;
    if (readiness == null) {
      return const SizedBox(
        height: 90,
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final examDay = DateTime(material.examDate!.year, material.examDate!.month,
        material.examDate!.day);

    return ExamReadinessCard(
      readiness: readiness,
      daysLeft: examDay.difference(today).inDays,
    );
  }
}

class _MasteryCard extends StatelessWidget {
  final AsyncValue<int> masteryAsync;
  const _MasteryCard({required this.masteryAsync});

  Color _color(int pct) {
    if (pct >= 80) return AppColors.success;
    if (pct >= 40) return AppColors.warning;
    return AppColors.error;
  }

  @override
  Widget build(BuildContext context) {
    final pct = masteryAsync.valueOrNull;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.military_tech_rounded,
                  size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              const Text('Mastery', style: AppTextStyles.labelMedium),
              const Spacer(),
              if (pct == null)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                )
              else
                Text(
                  pct > 0 ? '$pct%' : 'Not started',
                  style: AppTextStyles.labelLarge.copyWith(
                      color: pct > 0 ? _color(pct) : AppColors.textMuted),
                ),
            ],
          ),
          if (pct != null && pct > 0) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: pct / 100,
                minHeight: 7,
                backgroundColor: AppColors.surfaceVariant,
                valueColor: AlwaysStoppedAnimation(_color(pct)),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              pct >= 100
                  ? 'All questions mastered!'
                  : pct >= 80
                      ? 'Almost there — finish strong!'
                      : pct >= 40
                          ? 'Good progress — keep going!'
                          : 'Keep practicing to improve mastery',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ] else if (pct == 0) ...[
            const SizedBox(height: 6),
            Text(
              'Answer questions correctly 2× in a row to master them',
              style:
                  AppTextStyles.bodySmall.copyWith(color: AppColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _WeakTopicsCard extends StatelessWidget {
  final List<WeakTopic> topics;
  const _WeakTopicsCard({required this.topics});

  Color _color(int pct) {
    if (pct >= 80) return AppColors.success;
    if (pct >= 40) return AppColors.warning;
    return AppColors.error;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.gps_fixed_rounded,
                  size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              const Text('Focus Areas', style: AppTextStyles.labelMedium),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Topics with the most room to improve',
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < topics.length; i++) ...[
            _WeakTopicRow(
              topic: topics[i],
              color: _color(topics[i].masteryPercentage),
            ),
            if (i != topics.length - 1) const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _WeakTopicRow extends StatelessWidget {
  final WeakTopic topic;
  final Color color;
  const _WeakTopicRow({required this.topic, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                topic.topic,
                style: AppTextStyles.bodyMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${topic.masteryPercentage}%',
              style: AppTextStyles.labelMedium.copyWith(color: color),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: topic.masteryPercentage / 100,
            minHeight: 5,
            backgroundColor: AppColors.surfaceVariant,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ],
    );
  }
}

class _ExtractedTextSheet extends StatelessWidget {
  final String text;
  const _ExtractedTextSheet({required this.text});

  @override
  Widget build(BuildContext context) {
    final wordCount =
        text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, controller) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Row(
                children: [
                  const Text('Extracted Text',
                      style: AppTextStyles.headingSmall),
                  const Spacer(),
                  Text(
                    '$wordCount words',
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                child: SelectionArea(
                  child: Text(
                    text,
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                      height: 1.6,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Keeps this document's text on the device so it can be re-read with no
/// connection.
///
/// Separate from keeping a *quiz* offline: the questions generated from a
/// document are a few kilobytes, while the document itself is the one payload
/// large enough to need a budget. So this is opt-in per material rather than
/// something the automatic sync does for everything.
class _KeepOfflineTile extends StatefulWidget {
  final String materialId;
  const _KeepOfflineTile({required this.materialId});

  @override
  State<_KeepOfflineTile> createState() => _KeepOfflineTileState();
}

class _KeepOfflineTileState extends State<_KeepOfflineTile> {
  bool _busy = false;

  Future<void> _toggle(bool wantOffline) async {
    setState(() => _busy = true);
    final message = wantOffline
        ? _messageFor(await LibrarySync.pinMaterial(widget.materialId))
        : await LibrarySync
            .unpinMaterial(widget.materialId)
            .then((_) => 'No longer kept offline');

    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  String _messageFor(PinResult result) => switch (result) {
        PinResult.ready => 'Saved for offline reading',
        PinResult.queued =>
          "Saved — we'll download it next time you're online",
        PinResult.nothingToKeep =>
          "This material has no extracted text to keep",
        PinResult.tooLarge =>
          "This document is too large to keep on your device",
      };

  @override
  Widget build(BuildContext context) {
    if (!OfflineAccess.enabled) return const SizedBox.shrink();

    final pinned = OfflineStore.isMaterialPinned(widget.materialId);

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: pinned,
          onChanged: _busy ? null : _toggle,
          title: Text(
            'Keep offline',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
          subtitle: Text(
            pinned
                ? 'Readable without a connection'
                : 'Download the text to read it anywhere',
            style: AppTextStyles.caption.copyWith(color: AppColors.textMuted),
          ),
          secondary: Icon(
            pinned
                ? Icons.offline_pin_rounded
                : Icons.download_for_offline_outlined,
            size: 20,
            color: pinned ? AppColors.primary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
