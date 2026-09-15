import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../notes/screens/notes_list_screen.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/skeleton.dart';
import '../models/material_model.dart';
import '../utils/material_visuals.dart';
import '../../../shared/widgets/fade_slide_in.dart';
import '../models/subject_model.dart';
import '../providers/mastery_provider.dart';
import '../providers/material_delete_provider.dart';
import '../providers/materials_provider.dart';
import '../providers/subjects_provider.dart';

class MaterialsScreen extends ConsumerStatefulWidget {
  const MaterialsScreen({super.key});

  @override
  ConsumerState<MaterialsScreen> createState() => _MaterialsScreenState();
}

class _MaterialsScreenState extends ConsumerState<MaterialsScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _selectedSubjectId; // null = "All"

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final materialsAsync = ref.watch(materialsProvider);
    final subjectsAsync = ref.watch(subjectsProvider);
    final deletingMaterialId = ref.watch(materialDeleteProvider);

    // Documents and notes are both things you study from, so they share a tab
    // rather than spending one of the five bottom-nav slots. The title and the
    // tab bar are pinned above the scroll view so switching tabs does not also
    // scroll the header away.
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Row(
                  children: [
                    const Text('Materials', style: AppTextStyles.headingLarge),
                    const Spacer(),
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
              const TabBar(
                labelColor: AppColors.primary,
                unselectedLabelColor: AppColors.textSecondary,
                indicatorColor: AppColors.primary,
                labelStyle: AppTextStyles.labelLarge,
                tabs: [Tab(text: 'Documents'), Tab(text: 'My Notes')],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _buildDocuments(context, ref, materialsAsync, subjectsAsync,
                        deletingMaterialId),
                    const NotesListView(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDocuments(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<MaterialModel>> materialsAsync,
    AsyncValue<List<SubjectModel>> subjectsAsync,
    String? deletingMaterialId,
  ) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async {
        ref.invalidate(subjectsProvider);
        await ref.read(materialsProvider.notifier).refresh();
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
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
          // Subject filter chips
          subjectsAsync.when(
            loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
            error: (_, __) =>
                const SliverToBoxAdapter(child: SizedBox.shrink()),
            data: (subjects) => SliverToBoxAdapter(
              child: _SubjectFilterRow(
                subjects: subjects,
                selectedId: _selectedSubjectId,
                onSelected: (id) => setState(() => _selectedSubjectId = id),
                onAdd: () => _showCreateSubjectSheet(context),
                onDelete: (s) => _deleteSubject(s),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 8)),
          materialsAsync.when(
            loading: () => const SliverSkeletonList(count: 6),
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
              var filtered = _query.isEmpty
                  ? materials
                  : materials
                      .where((m) =>
                          m.title.toLowerCase().contains(_query) ||
                          (m.fileName?.toLowerCase().contains(_query) ?? false))
                      .toList();

              if (_selectedSubjectId != null) {
                filtered = filtered
                    .where((m) => m.subjectId == _selectedSubjectId)
                    .toList();
              }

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
                          _query.isNotEmpty
                              ? 'No results for "$_query"'
                              : _selectedSubjectId != null
                                  ? 'No materials in this subject'
                                  : 'No materials yet',
                          style: AppTextStyles.labelLarge
                              .copyWith(color: AppColors.textSecondary),
                        ),
                        if (_query.isEmpty && _selectedSubjectId == null) ...[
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

              final masteryMap =
                  ref.watch(allMaterialsMasteryProvider).valueOrNull ?? {};
              final subjectMap = {
                for (final s in subjectsAsync.valueOrNull ?? []) s.id: s,
              };

              // Mastery is the only progress signal available on this
              // surface. Only promote material that has been started and
              // is still incomplete; otherwise the library stays neutral.
              MaterialModel? continuingMaterial;
              for (final material in filtered) {
                final mastery = masteryMap[material.id] ?? 0;
                if (material.isReady && mastery > 0 && mastery < 100) {
                  continuingMaterial = material;
                  break;
                }
              }

              final libraryHeaderIndex = continuingMaterial == null ? 0 : 1;

              return SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: EntranceScope(
                  child: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (ctx, i) {
                        final currentMaterial = continuingMaterial;
                        if (currentMaterial != null && i == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 24),
                            child: _ContinueStudyingCard(
                              material: currentMaterial,
                              subject: currentMaterial.subjectId != null
                                  ? subjectMap[currentMaterial.subjectId]
                                  : null,
                              mastery: masteryMap[currentMaterial.id] ?? 0,
                              onTap: () => context.push(
                                '/materials/${currentMaterial.id}',
                              ),
                            ),
                          );
                        }

                        if (i == libraryHeaderIndex) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('All materials',
                                    style: AppTextStyles.headingSmall),
                                Text(
                                  '${filtered.length}',
                                  style: AppTextStyles.labelMedium
                                      .copyWith(color: AppColors.textMuted),
                                ),
                              ],
                            ),
                          );
                        }

                        final m = filtered[i - libraryHeaderIndex - 1];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: FadeSlideIn.listItem(
                            index: i - libraryHeaderIndex - 1,
                            child: _MaterialListItem(
                              material: m,
                              subject: m.subjectId != null
                                  ? subjectMap[m.subjectId]
                                  : null,
                              mastery: masteryMap[m.id] ?? 0,
                              onTap: () => context.push('/materials/${m.id}'),
                              isDeleting: deletingMaterialId == m.id,
                              onDelete: () => _deleteMaterial(m),
                              onMoveToSubject: () =>
                                  _showMoveToSubjectSheet(context, m),
                            ),
                          ),
                        );
                      },
                      childCount: filtered.length + libraryHeaderIndex + 1,
                    ),
                  ),
                ),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 20)),
        ],
      ),
    );
  }

  Future<void> _deleteMaterial(MaterialModel material) async {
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

    if (!confirmed || !mounted) return;

    try {
      await ref
          .read(materialDeleteProvider.notifier)
          .deleteMaterial(material.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('"${material.title}" deleted.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _deleteSubject(SubjectModel subject) async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Delete "${subject.name}"?'),
            content:
                const Text('Materials in this subject will become unassigned.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete',
                    style: TextStyle(color: AppColors.error)),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed || !mounted) return;

    if (_selectedSubjectId == subject.id) {
      setState(() => _selectedSubjectId = null);
    }

    await ref.read(subjectsProvider.notifier).deleteSubject(subject.id);
    if (!mounted) return;
    // Refresh materials so orphaned subject_ids are cleared in local state
    await ref.read(materialsProvider.notifier).refresh();
  }

  Future<void> _showCreateSubjectSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreateSubjectSheet(
        onCreated: (subject) => setState(() => _selectedSubjectId = subject.id),
      ),
    );
  }

  Future<void> _showMoveToSubjectSheet(
      BuildContext context, MaterialModel material) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _MoveToSubjectSheet(material: material),
    );
  }
}

// ---------------------------------------------------------------------------
// Subject filter row
// ---------------------------------------------------------------------------

class _SubjectFilterRow extends StatelessWidget {
  final List<SubjectModel> subjects;
  final String? selectedId;
  final ValueChanged<String?> onSelected;
  final VoidCallback onAdd;
  final ValueChanged<SubjectModel> onDelete;

  const _SubjectFilterRow({
    required this.subjects,
    required this.selectedId,
    required this.onSelected,
    required this.onAdd,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          _SubjectChip(
            label: 'All',
            color: AppColors.primary,
            isSelected: selectedId == null,
            onTap: () => onSelected(null),
          ),
          ...subjects.map(
            (s) => Padding(
              padding: const EdgeInsets.only(left: 8),
              child: _SubjectChip(
                label: s.name,
                color: s.color,
                isSelected: selectedId == s.id,
                onTap: () => onSelected(s.id),
                onLongPress: () => onDelete(s),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: GestureDetector(
              onTap: onAdd,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.add_rounded,
                        size: 14, color: AppColors.textMuted),
                    SizedBox(width: 4),
                    Text('New',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textMuted,
                        )),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubjectChip extends StatelessWidget {
  final String label;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _SubjectChip({
    required this.label,
    required this.color,
    required this.isSelected,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? color : color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isSelected ? Colors.white : color,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Material list item
// ---------------------------------------------------------------------------

class _MaterialListItem extends StatelessWidget {
  final MaterialModel material;
  final SubjectModel? subject;
  final int mastery;
  final VoidCallback onTap;
  final bool isDeleting;
  final Future<void> Function() onDelete;
  final VoidCallback onMoveToSubject;

  const _MaterialListItem({
    required this.material,
    required this.subject,
    required this.mastery,
    required this.onTap,
    required this.isDeleting,
    required this.onDelete,
    required this.onMoveToSubject,
  });

  @override
  Widget build(BuildContext context) {
    final color = materialAccentColor(material);
    final metadata = _materialMetadata(material, subject);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Ink(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          children: [
            Hero(
              tag: materialHeroTag(material),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(materialIcon(material), color: color, size: 22),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _displayTitle(material),
                    style: AppTextStyles.labelLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    metadata,
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (mastery > 0 && material.isReady) ...[
                    const SizedBox(height: 7),
                    _MasteryProgress(percentage: mastery),
                  ],
                ],
              ),
            ),
            if (isDeleting)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              PopupMenuButton<String>(
                onSelected: (value) async {
                  if (value == 'delete') {
                    await onDelete();
                  } else if (value == 'move') {
                    onMoveToSubject();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem<String>(
                    value: 'move',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.folder_outlined,
                            size: 16, color: AppColors.textSecondary),
                        SizedBox(width: 8),
                        Text('Move to Subject'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Text('Delete'),
                  ),
                ],
                icon: const Icon(
                  Icons.more_vert_rounded,
                  color: AppColors.textMuted,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Study progress
// ---------------------------------------------------------------------------

class _ContinueStudyingCard extends StatelessWidget {
  final MaterialModel material;
  final SubjectModel? subject;
  final int mastery;
  final VoidCallback onTap;

  const _ContinueStudyingCard({
    required this.material,
    required this.subject,
    required this.mastery,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = materialAccentColor(material);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Ink(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'CONTINUE STUDYING',
              style: TextStyle(
                color: Color(0xFFDDE0FF),
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(materialIcon(material), color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayTitle(material),
                        style: AppTextStyles.labelLarge
                            .copyWith(color: Colors.white),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subject?.name ?? 'Study material',
                        style: AppTextStyles.bodySmall
                            .copyWith(color: const Color(0xFFDDE0FF)),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward_rounded, color: Colors.white),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: mastery / 100,
                      minHeight: 5,
                      backgroundColor: Colors.white.withValues(alpha: 0.2),
                      valueColor:
                          const AlwaysStoppedAnimation(AppColors.accent),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '$mastery% mastered',
                  style: AppTextStyles.caption
                      .copyWith(color: const Color(0xFFDDE0FF)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MasteryProgress extends StatelessWidget {
  final int percentage;
  const _MasteryProgress({required this.percentage});

  @override
  Widget build(BuildContext context) {
    final color = percentage >= 80
        ? AppColors.success
        : percentage >= 40
            ? AppColors.warning
            : AppColors.info;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: percentage / 100,
              minHeight: 4,
              backgroundColor: AppColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text('$percentage%',
            style: AppTextStyles.caption.copyWith(color: color)),
      ],
    );
  }
}

String _materialMetadata(MaterialModel material, SubjectModel? subject) {
  final type = material.isTopic
      ? 'Topic'
      : material.fileExtension.isEmpty
          ? 'Document'
          : material.fileExtension.toUpperCase();
  final classification = subject?.name;
  final status = switch (material.status) {
    'processing' => 'Preparing study tools',
    'embedding' => 'Preparing study tools',
    'error' => 'Processing needs attention',
    _ => null,
  };
  return [
    type,
    if (classification != null) classification,
    if (status != null) status
  ].join(' · ');
}

String _displayTitle(MaterialModel material) {
  var title = material.title.trim();
  if (!material.isTopic) {
    title = title.replaceAll(
        RegExp(r'\s*\[Auto-saved\]', caseSensitive: false), '');
    if (material.fileExtension.isNotEmpty) {
      title = title.replaceFirst(
        RegExp(r'\.' + RegExp.escape(material.fileExtension) + r'$',
            caseSensitive: false),
        '',
      );
    }
  }
  return title.replaceAll(RegExp(r'\s+'), ' ').trim();
}

// ---------------------------------------------------------------------------
// Create Subject bottom sheet
// ---------------------------------------------------------------------------

class _CreateSubjectSheet extends ConsumerStatefulWidget {
  final ValueChanged<SubjectModel> onCreated;

  const _CreateSubjectSheet({required this.onCreated});

  @override
  ConsumerState<_CreateSubjectSheet> createState() =>
      _CreateSubjectSheetState();
}

class _CreateSubjectSheetState extends ConsumerState<_CreateSubjectSheet> {
  final _nameController = TextEditingController();
  String _selectedColor = '#4B50C8';
  bool _saving = false;

  static const _palette = [
    '#4B50C8', // primary
    '#3B82F6', // info/blue
    '#22C55E', // success/green
    '#F59E0B', // warning/amber
    '#EF4444', // error/red
    '#00E5CC', // accent/teal
    '#FF6B35', // orange
    '#8B5CF6', // purple
  ];

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Color _hexToColor(String hex) {
    final h = hex.replaceFirst('#', '');
    return Color(int.parse('FF$h', radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        24,
        16,
        24,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text('New Subject', style: AppTextStyles.headingSmall),
          const SizedBox(height: 16),
          TextField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              hintText: 'e.g. Year 3 Medicine',
              filled: true,
              fillColor: AppColors.surfaceVariant,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'COLOR',
            style:
                AppTextStyles.overline.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          Row(
            children: _palette.map((hex) {
              final color = _hexToColor(hex);
              final isSelected = _selectedColor == hex;
              return Padding(
                padding: const EdgeInsets.only(right: 10),
                child: GestureDetector(
                  onTap: () => setState(() => _selectedColor = hex),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: isSelected
                          ? Border.all(color: Colors.white, width: 2)
                          : null,
                      boxShadow: isSelected
                          ? [
                              BoxShadow(
                                color: color.withValues(alpha: 0.5),
                                blurRadius: 8,
                                spreadRadius: 2,
                              )
                            ]
                          : null,
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, color: Colors.white, size: 14)
                        : null,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2),
                    )
                  : const Text(
                      'Create Subject',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w700),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;

    setState(() => _saving = true);
    try {
      final subject = await ref
          .read(subjectsProvider.notifier)
          .create(name, _selectedColor);
      if (mounted) {
        Navigator.of(context).pop();
        widget.onCreated(subject);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e,
                context: 'create-subject', action: 'create the subject')),
            behavior: SnackBarBehavior.floating,
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Move to Subject bottom sheet
// ---------------------------------------------------------------------------

class _MoveToSubjectSheet extends ConsumerWidget {
  final MaterialModel material;

  const _MoveToSubjectSheet({required this.material});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subjects = ref.watch(subjectsProvider).valueOrNull ?? [];

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text('Move to Subject', style: AppTextStyles.headingSmall),
          const SizedBox(height: 4),
          Text(
            material.title,
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 16),
          _SubjectTile(
            label: 'No Subject',
            color: AppColors.textMuted,
            isSelected: material.subjectId == null,
            onTap: () async {
              Navigator.of(context).pop();
              await ref
                  .read(materialsProvider.notifier)
                  .assignToSubject(material.id, null);
            },
          ),
          if (subjects.isNotEmpty) const Divider(height: 8),
          ...subjects.map(
            (s) => _SubjectTile(
              label: s.name,
              color: s.color,
              isSelected: material.subjectId == s.id,
              onTap: () async {
                Navigator.of(context).pop();
                await ref
                    .read(materialsProvider.notifier)
                    .assignToSubject(material.id, s.id);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SubjectTile extends StatelessWidget {
  final String label;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  const _SubjectTile({
    required this.label,
    required this.color,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          shape: BoxShape.circle,
        ),
        child: isSelected
            ? Icon(Icons.check_rounded, size: 16, color: color)
            : null,
      ),
      title: Text(
        label,
        style: AppTextStyles.labelLarge.copyWith(
          color: isSelected ? color : AppColors.textPrimary,
        ),
      ),
      onTap: onTap,
    );
  }
}
