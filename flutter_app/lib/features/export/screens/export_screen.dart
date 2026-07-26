import 'dart:convert';
import 'dart:io'
    if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';

class ExportScreen extends ConsumerWidget {
  const ExportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materialsAsync = ref.watch(materialsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: const Text('Export Data', style: AppTextStyles.headingSmall),
      ),
      body: materialsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(
                friendlyError(e,
                    context: 'export-materials', action: 'load your materials'),
                style: AppTextStyles.bodyMedium)),
        data: (materials) => _ExportBody(materials: materials),
      ),
    );
  }
}

class _ExportBody extends ConsumerStatefulWidget {
  final List<MaterialModel> materials;
  const _ExportBody({required this.materials});

  @override
  ConsumerState<_ExportBody> createState() => _ExportBodyState();
}

class _ExportBodyState extends ConsumerState<_ExportBody> {
  String _selectedFormat = 'csv';
  String? _selectedMaterialId;
  bool _exporting = false;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Info banner
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border:
                  Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
            ),
            child: const Row(
              children: [
                Icon(Icons.download_rounded,
                    color: AppColors.primary, size: 18),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Export your study sets as CSV or JSON files you can open in Excel, Anki, or any spreadsheet app.',
                    style: AppTextStyles.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Format picker
          const Text('FORMAT', style: AppTextStyles.overline),
          const SizedBox(height: 10),
          Row(
            children: [
              _FormatChip(
                label: 'CSV',
                icon: Icons.table_chart_rounded,
                selected: _selectedFormat == 'csv',
                onTap: () => setState(() => _selectedFormat = 'csv'),
              ),
              const SizedBox(width: 12),
              _FormatChip(
                label: 'JSON',
                icon: Icons.code_rounded,
                selected: _selectedFormat == 'json',
                onTap: () => setState(() => _selectedFormat = 'json'),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Material picker
          const Text('MATERIAL', style: AppTextStyles.overline),
          const SizedBox(height: 10),
          if (widget.materials.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'No materials yet. Upload a document first.',
                style: AppTextStyles.bodySmall,
              ),
            )
          else
            Column(
              children: [
                _MaterialTile(
                  label: 'All Materials',
                  icon: Icons.folder_rounded,
                  selected: _selectedMaterialId == null,
                  onTap: () => setState(() => _selectedMaterialId = null),
                ),
                const SizedBox(height: 8),
                for (final m in widget.materials) ...[
                  _MaterialTile(
                    label: m.title,
                    icon: m.isPdf
                        ? Icons.picture_as_pdf_rounded
                        : m.isImage
                            ? Icons.image_rounded
                            : Icons.description_rounded,
                    selected: _selectedMaterialId == m.id,
                    onTap: () => setState(() => _selectedMaterialId = m.id),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          const SizedBox(height: 32),

          // Export button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _exporting ? null : _export,
              icon: _exporting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.download_rounded, size: 18),
              label: Text(_exporting
                  ? 'Exporting…'
                  : 'Export ${_selectedFormat.toUpperCase()}'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                disabledBackgroundColor:
                    AppColors.primary.withValues(alpha: 0.5),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                textStyle: AppTextStyles.buttonText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _export() async {
    final allowed = await UpgradeGuard.checkExport(context, ref);
    if (!allowed || !mounted) return;

    setState(() => _exporting = true);
    try {
      final sb = Supabase.instance.client;
      final userId = sb.auth.currentUser?.id;
      if (userId == null) return;

      // Fetch all study sets for the user (optionally filtered)
      var query = sb
          .from('study_sets')
          .select('id, type, material_id, created_at, materials(title)')
          .eq('user_id', userId);

      if (_selectedMaterialId != null) {
        query = query.eq('material_id', _selectedMaterialId!);
      }
      final sets = await query;

      // Fetch the cards for each study set
      final allRows = <Map<String, dynamic>>[];
      for (final s in sets as List) {
        final type = s['type'] as String;
        final setId = s['id'] as String;
        final matTitle =
            (s['materials'] as Map<String, dynamic>?)?['title'] as String? ??
                'Unknown';

        if (type == 'flashcard') {
          final cards = await sb
              .from('flashcards')
              .select('front, back')
              .eq('study_set_id', setId);
          for (final c in cards as List) {
            allRows.add({
              'material': matTitle,
              'type': 'flashcard',
              'front': c['front'],
              'back': c['back'],
            });
          }
        } else if (type == 'mcq') {
          final questions = await sb
              .from('mcq_questions')
              .select('question, options, correct_index, explanation')
              .eq('study_set_id', setId);
          for (final q in questions as List) {
            allRows.add({
              'material': matTitle,
              'type': 'mcq',
              'question': q['question'],
              'options': (q['options'] as List).join(' | '),
              'correct_index': q['correct_index'],
              'explanation': q['explanation'] ?? '',
            });
          }
        } else if (type == 'fill_blank') {
          final items = await sb
              .from('fill_blank_items')
              .select('sentence, answer, context')
              .eq('study_set_id', setId);
          for (final i in items as List) {
            allRows.add({
              'material': matTitle,
              'type': 'fill_blank',
              'sentence': i['sentence'],
              'answer': i['answer'],
              'context': i['context'] ?? '',
            });
          }
        }
      }

      final content =
          _selectedFormat == 'csv' ? _toCsv(allRows) : _toJson(allRows);
      final ext = _selectedFormat == 'csv' ? 'csv' : 'json';

      final dir = await getTemporaryDirectory();
      final file = File(
          '${dir.path}/examsaver_export_${DateTime.now().millisecondsSinceEpoch}.$ext');
      await file.writeAsString(content);

      if (!mounted) return;
      await Share.shareXFiles(
        [
          XFile(file.path,
              mimeType:
                  _selectedFormat == 'csv' ? 'text/csv' : 'application/json')
        ],
        subject: 'ExamSaver Study Data Export',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'export', action: 'export your material')),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _toCsv(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return 'No data found.';
    final headers = rows.first.keys.toList();
    final lines = [
      headers.join(','),
      for (final row in rows)
        headers
            .map((h) => '"${(row[h]?.toString() ?? '').replaceAll('"', '""')}"')
            .join(','),
    ];
    return lines.join('\n');
  }

  String _toJson(List<Map<String, dynamic>> rows) {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(rows);
  }
}

class _FormatChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _FormatChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 18,
                color: selected ? Colors.white : AppColors.textSecondary),
            const SizedBox(width: 8),
            Text(
              label,
              style: AppTextStyles.labelLarge.copyWith(
                color: selected ? Colors.white : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MaterialTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _MaterialTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.08)
              : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? AppColors.primary.withValues(alpha: 0.4)
                : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon,
                color: selected ? AppColors.primary : AppColors.textSecondary,
                size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label,
                  style: AppTextStyles.labelLarge.copyWith(
                    color: selected ? AppColors.primary : AppColors.textPrimary,
                  )),
            ),
            if (selected)
              const Icon(Icons.check_circle_rounded,
                  color: AppColors.primary, size: 18),
          ],
        ),
      ),
    );
  }
}
