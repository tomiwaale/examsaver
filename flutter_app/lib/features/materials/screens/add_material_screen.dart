import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import 'dart:io'
    if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import '../providers/material_upload_provider.dart';
import '../../achievements/models/badge_model.dart';
import '../../achievements/providers/achievements_provider.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../../core/router/app_router.dart';
import '../../practice/widgets/topic_quiz_sheet.dart';

class AddMaterialScreen extends ConsumerStatefulWidget {
  const AddMaterialScreen({super.key});

  @override
  ConsumerState<AddMaterialScreen> createState() => _AddMaterialScreenState();
}

class _AddMaterialScreenState extends ConsumerState<AddMaterialScreen> {
  Future<void> _pickAndUpload() async {
    // Check upload quota before even opening the file picker
    if (!mounted) return;
    final allowed = await UpgradeGuard.checkUploadQuota(context, ref);
    if (!allowed) return;

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'pdf',
        'pptx',
        'ppt',
        'docx',
        'txt',
        'png',
        'jpg',
        'jpeg',
        'm4a',
        'mp3',
        'wav',
        'mp4',
        'mov',
      ],
      withData: kIsWeb,
    );

    if (result == null) return;
    final picked = result.files.single;

    if (kIsWeb) {
      // Web: path is unavailable — use in-memory bytes instead
      final bytes = picked.bytes;
      if (bytes == null) return;

      if (!mounted) return;
      final sizeMb = bytes.length / (1024 * 1024);
      final sizeOk = await UpgradeGuard.checkFileSizeMb(context, ref, sizeMb);
      if (!sizeOk) return;

      ref.read(materialUploadProvider.notifier).uploadBytes(bytes, picked.name);
    } else {
      if (picked.path == null) return;
      final file = File(picked.path!);

      if (!mounted) return;
      final sizeOk = await UpgradeGuard.checkFileSize(context, ref, file);
      if (!sizeOk) return;

      ref.read(materialUploadProvider.notifier).uploadFile(file, picked.name);
    }
  }

  Future<void> _showPasteTextSheet() async {
    final titleController = TextEditingController();
    final textController = TextEditingController();

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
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
              const Text('Paste Text', style: AppTextStyles.headingSmall),
              const SizedBox(height: 16),
              TextField(
                controller: titleController,
                decoration: InputDecoration(
                  labelText: 'Title',
                  hintText: 'e.g. Lecture 4 Notes',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: textController,
                maxLines: 7,
                decoration: InputDecoration(
                  labelText: 'Your text',
                  hintText: 'Paste or type your notes here…',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 20),
              StatefulBuilder(builder: (ctx2, setSheetState) {
                return SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () {
                      final text = textController.text.trim();
                      final title = titleController.text.trim();
                      if (text.isEmpty) return;
                      Navigator.of(ctx).pop(true);
                      _uploadPastedText(
                          title.isEmpty ? 'Pasted Text' : title, text);
                    },
                    child: const Text('Upload',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true) {
      titleController.dispose();
      textController.dispose();
    }
  }

  Future<void> _uploadPastedText(String title, String text) async {
    if (!mounted) return;
    final allowed = await UpgradeGuard.checkUploadQuota(context, ref);
    if (!allowed) return;

    final notifier = ref.read(materialUploadProvider.notifier);

    // In the browser there is no temp directory to write to and no file path
    // to upload from: path_provider has no web implementation and the dart:io
    // File above is the stub. Send the text straight through as bytes, the
    // same way the web branch of _pickAndUpload does.
    if (kIsWeb) {
      notifier.uploadBytes(Uint8List.fromList(utf8.encode(text)), '$title.txt');
      return;
    }

    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$title.txt');
    await file.writeAsString(text);
    notifier.uploadFile(file, '$title.txt');
  }

  /// [youtubeFirst] only changes which example leads the sheet's copy —
  /// the field accepts every link kind either way.
  Future<void> _showAddLinkSheet({bool youtubeFirst = false}) async {
    if (!mounted) return;
    final allowed = await UpgradeGuard.checkUploadQuota(context, ref);
    if (!allowed) return;
    if (!mounted) return;

    final urlController = TextEditingController();
    final titleController = TextEditingController();
    final youtubeLocked = !ref.read(planLimitsProvider).canYoutubeImport;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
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
              Text(youtubeFirst ? 'Add a YouTube link' : 'Add a Link',
                  style: AppTextStyles.headingSmall),
              const SizedBox(height: 4),
              Text(
                youtubeLocked
                    ? 'Webpage, Google Doc/Slides, or a direct audio/video '
                        'link. YouTube videos need Standard or Premium.'
                    : 'YouTube video, webpage, Google Doc/Slides, or a direct '
                        'audio/video link.',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: urlController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'Link',
                  hintText: youtubeFirst
                      ? 'https://youtube.com/watch?v=…'
                      : 'https://…',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: titleController,
                decoration: InputDecoration(
                  labelText: 'Title (optional)',
                  hintText: 'e.g. Lecture 4 Recording',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    if (urlController.text.trim().isEmpty) return;
                    Navigator.of(ctx).pop(true);
                  },
                  child: const Text('Add Link',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final url = urlController.text.trim();
    final title = titleController.text.trim();
    urlController.dispose();
    titleController.dispose();

    if (confirmed != true || url.isEmpty || !mounted) return;

    // YouTube is the one paid-only link kind. Checking here rather than at the
    // sheet's Add button keeps the paywall off webpage/Docs/audio links, and
    // beats the backend's 402 so the user never sees the request fail.
    if (!await UpgradeGuard.checkYoutubeImport(context, ref, url)) return;
    if (!mounted) return;

    ref
        .read(materialUploadProvider.notifier)
        .uploadUrl(url, title.isEmpty ? url : title);
  }

  @override
  Widget build(BuildContext context) {
    final uploadState = ref.watch(materialUploadProvider);

    ref.listen(materialUploadProvider, (prev, next) {
      if (!prev!.isSuccess && next.isSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Material is ready. Choose how you want to process it next.'),
          ),
        );
        awardBadgeIfNew(BadgeId.firstUpload, context: context, ref: ref);
        final materialId = next.materialId;
        ref.read(materialUploadProvider.notifier).reset();
        if (materialId != null && context.mounted) {
          context.go('/materials/$materialId?prompt=process');
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      }

      // 402 from backend — show paywall with the right reason
      if (next.upgradeRequired != null &&
          next.upgradeRequired != prev.upgradeRequired) {
        final detail = next.upgradeRequired!;
        ref.read(materialUploadProvider.notifier).reset();
        UpgradeGuard.handleBackendUpgradeError(
          context,
          ref,
          reason: detail['reason'] as String? ?? 'generic',
          message: detail['message'] as String? ?? 'Upgrade required.',
        );
      }

      if (next.error != null && next.error != prev.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.error!),
            backgroundColor: AppColors.error,
          ),
        );
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add New Material'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Turn files, links, notes, or a quick topic into quizzes and flashcards.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 18),

            _PrimaryUploadPanel(onBrowse: _pickAndUpload),
            const SizedBox(height: 14),

            // YouTube is the link kind people ask for by name, and the only
            // paid one. Buried as a third of the "Add a Link" subtitle nobody
            // found it, so it gets its own row and its own icon.
            _YoutubeCard(onTap: () => _showAddLinkSheet(youtubeFirst: true)),
            const SizedBox(height: 24),

            const Text('Other ways to add material',
                style: AppTextStyles.labelLarge),
            const SizedBox(height: 12),
            _UploadOptionGrid(
              children: [
                _UploadOption(
                  icon: Icons.content_paste_rounded,
                  title: 'Paste Text',
                  subtitle: 'Notes or an article',
                  onTap: _showPasteTextSheet,
                ),
                _UploadOption(
                  icon: Icons.link_rounded,
                  title: 'Web Link',
                  subtitle: 'Page or Google Doc',
                  onTap: () => _showAddLinkSheet(),
                ),
                // No file to upload — the quiz itself becomes the material, so it
                // lands in this list alongside everything else.
                _UploadOption(
                  icon: Icons.bolt_rounded,
                  title: 'Start from Topic',
                  subtitle: 'Quiz in seconds',
                  onTap: () => showTopicQuizSheet(context),
                ),
                _UploadOption(
                  icon: Icons.mic_rounded,
                  title: 'Record Audio',
                  subtitle: 'Lecture or ward round',
                  onTap: () => context.push(AppRoutes.recordNote),
                ),
              ],
            ),

            // AI Processing card (shown while processing)
            if (uploadState.isUploading) ...[
              const SizedBox(height: 24),
              _AiProcessingCard(
                progress: uploadState.progress,
                statusLabel: uploadState.statusLabel,
                processingStatus: uploadState.processingStatus,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One accepted-format family, as shown in the "What you can upload" list.
///
/// Kept beside [_AddMaterialScreenState._pickAndUpload] on purpose: that
/// method's `allowedExtensions` is what the picker actually enforces, and the
/// two drifted before — the old copy advertised "PDF, PPTX, DOCX, TXT, images,
/// audio, or video" while the picker also took .ppt. Change one, change both.
class _FormatFamily {
  final IconData icon;
  final String label;
  final String extensions;
  final String hint;

  const _FormatFamily(this.icon, this.label, this.extensions, this.hint);
}

const _formatFamilies = <_FormatFamily>[
  _FormatFamily(Icons.picture_as_pdf_rounded, 'Documents',
      'PDF · DOCX · PPTX · PPT · TXT', 'Lecture slides, notes, past papers'),
  _FormatFamily(Icons.image_rounded, 'Images', 'PNG · JPG · JPEG',
      'Photos of handwritten notes or a whiteboard'),
  _FormatFamily(Icons.graphic_eq_rounded, 'Audio', 'MP3 · M4A · WAV',
      'Recorded lectures — we transcribe them'),
  _FormatFamily(Icons.movie_rounded, 'Video', 'MP4 · MOV',
      'Screen recordings and lecture captures'),
];

class _PrimaryUploadPanel extends ConsumerWidget {
  final VoidCallback onBrowse;

  const _PrimaryUploadPanel({required this.onBrowse});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The old copy hard-coded "up to 50MB", which was wrong on every plan —
    // free is 5MB, Standard 25MB, Premium 100MB. Read the real ceiling so the
    // user learns their limit here rather than from a rejected upload.
    final maxMb = ref.watch(planLimitsProvider).maxFileSizeMb;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.upload_file_rounded,
                    color: AppColors.primary, size: 24),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Text('Upload a study file',
                    style: AppTextStyles.headingSmall),
              ),
            ],
          ),
          const SizedBox(height: 18),
          GestureDetector(
            onTap: onBrowse,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
              decoration: BoxDecoration(
                color: AppColors.surfaceVariant,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  const Icon(Icons.add_rounded,
                      color: AppColors.primary, size: 30),
                  const SizedBox(height: 8),
                  Text(
                    'Drop files here or browse',
                    style: AppTextStyles.bodyMedium
                        .copyWith(color: AppColors.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          ExamSaverButton(
            label: 'Browse Files',
            icon: Icons.folder_open_rounded,
            onTap: onBrowse,
          ),

          // ── What you can upload ───────────────────────────────────────────
          // The whole point of this panel: a student arriving with a folder of
          // mixed material should be able to tell, without tapping anything,
          // whether the thing in their hand is something we take.
          const SizedBox(height: 20),
          const Divider(height: 1, color: AppColors.divider),
          const SizedBox(height: 16),
          Text('WHAT YOU CAN UPLOAD',
              style: AppTextStyles.overline
                  .copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: 12),
          for (final family in _formatFamilies) ...[
            _FormatRow(family: family),
            if (family != _formatFamilies.last) const SizedBox(height: 12),
          ],
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceVariant,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded,
                    size: 16, color: AppColors.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Up to ${maxMb}MB per file on your plan.',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FormatRow extends StatelessWidget {
  final _FormatFamily family;

  const _FormatRow({required this.family});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(family.icon, color: AppColors.primary, size: 17),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(family.label, style: AppTextStyles.labelMedium),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      family.extensions,
                      style: AppTextStyles.labelSmall
                          .copyWith(color: AppColors.primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                family.hint,
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// YouTube import, promoted out of the "Add a Link" subtitle.
///
/// Uses [Icons.smart_display_rounded] — the play-badge glyph — tinted YouTube
/// red rather than shipping the trademarked logo as an asset. It reads as
/// YouTube at a glance without redistributing Google's brand file.
class _YoutubeCard extends ConsumerWidget {
  final VoidCallback onTap;

  const _YoutubeCard({required this.onTap});

  static const Color _youtubeRed = Color(0xFFFF0033);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Locked on free. Shown, not hidden: the card is how people discover the
    // feature exists, and the paywall explains the rest when they tap.
    final locked = !ref.watch(planLimitsProvider).canYoutubeImport;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _youtubeRed.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: _youtubeRed.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.smart_display_rounded,
                  color: _youtubeRed, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Flexible(
                        child: Text('YouTube video',
                            style: AppTextStyles.labelLarge),
                      ),
                      if (locked) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text('Standard',
                              style: AppTextStyles.labelSmall
                                  .copyWith(color: AppColors.primary)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Paste a lecture or tutorial link — we quiz you on it.',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.textMuted, size: 20),
          ],
        ),
      ),
    );
  }
}

class _UploadOptionGrid extends StatelessWidget {
  final List<Widget> children;

  const _UploadOptionGrid({required this.children});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Measured against the width this grid actually gets, which is the
        // screen minus the page's 20pt side padding. The old threshold of 360
        // was screen-sized, so a 390pt phone handed the grid 350 and dropped
        // to a single column — every standard phone got the narrow layout.
        final columns = constraints.maxWidth >= 320 ? 2 : 1;
        final gap = columns == 2 ? 12.0 : 10.0;
        final itemWidth =
            (constraints.maxWidth - (gap * (columns - 1))) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children)
              SizedBox(width: itemWidth, child: child),
          ],
        );
      },
    );
  }
}

class _UploadOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _UploadOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;

    return Opacity(
      opacity: enabled ? 1 : 0.58,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 124),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: enabled ? Colors.transparent : AppColors.border,
            ),
          ),
          // Stacked rather than side-by-side: at two columns on a narrow phone
          // the old Row left the text about 100px, which broke "Start from
          // Topic" and "Notes or articles" across lines mid-phrase.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: AppColors.primary, size: 20),
                  ),
                  const Spacer(),
                  if (enabled)
                    const Icon(Icons.chevron_right_rounded,
                        color: AppColors.textMuted, size: 20)
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceVariant,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Soon',
                        style: AppTextStyles.labelSmall
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(title, style: AppTextStyles.labelLarge),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AiProcessingCard extends StatelessWidget {
  final double progress;
  final String statusLabel;
  final String processingStatus;

  const _AiProcessingCard({
    required this.progress,
    required this.statusLabel,
    required this.processingStatus,
  });

  @override
  Widget build(BuildContext context) {
    // Only promise a safe exit once the bytes have landed server-side —
    // while the multipart request is still in flight, leaving can kill it.
    final handedOff =
        processingStatus == 'processing' || processingStatus == 'embedding';
    final textExtractionReady =
        processingStatus == 'embedding' || processingStatus == 'ready';
    final searchIndexReady = processingStatus == 'ready';
    final textExtractionStatus = switch (processingStatus) {
      'embedding' || 'ready' => 'Ready',
      'processing' => 'Running…',
      _ => 'Queued',
    };
    final searchIndexStatus = switch (processingStatus) {
      'embedding' => 'Running…',
      'ready' => 'Ready',
      _ => 'Queued',
    };

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.auto_awesome_rounded,
                    color: AppColors.accent, size: 18),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('AI is reading your notes…',
                      style: AppTextStyles.labelLarge),
                  Text(
                    statusLabel.isEmpty
                        ? 'Preparing your material so you can choose what to generate next.'
                        : statusLabel,
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('PREPARATION PROGRESS', style: AppTextStyles.overline),
              Text('${(progress * 100).toInt()}%',
                  style: AppTextStyles.labelMedium),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: AppColors.surfaceVariant,
              valueColor: const AlwaysStoppedAnimation(AppColors.accent),
            ),
          ),
          const SizedBox(height: 16),
          _StatusRow(
              icon: Icons.description_rounded,
              label: 'TEXT EXTRACTION',
              status: textExtractionStatus,
              ready: textExtractionReady),
          const SizedBox(height: 10),
          _StatusRow(
              icon: Icons.quiz_rounded,
              label: 'SEARCH INDEX',
              status: searchIndexStatus,
              ready: searchIndexReady),
          const SizedBox(height: 10),
          _StatusRow(
              icon: Icons.style_rounded,
              label: 'STUDY MODES',
              status: progress >= 1.0 ? 'Choose next' : 'Waiting for document',
              ready: progress >= 1.0),
          if (handedOff) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.notifications_active_rounded,
                    size: 16, color: AppColors.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "You can leave this screen — we'll notify you when it's "
                    'ready, and it keeps processing either way.',
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => context.go('/materials'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: AppColors.primary,
                ),
                child: const Text('Browse my materials'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String status;
  final bool ready;

  const _StatusRow({
    required this.icon,
    required this.label,
    required this.status,
    required this.ready,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: AppColors.surfaceVariant,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: AppColors.textSecondary, size: 16),
        ),
        const SizedBox(width: 12),
        Text(label,
            style: AppTextStyles.labelMedium
                .copyWith(color: AppColors.textSecondary)),
        const Spacer(),
        Text(
          status,
          style: AppTextStyles.bodySmall.copyWith(
            color: ready ? AppColors.success : AppColors.textMuted,
            fontStyle: ready ? FontStyle.normal : FontStyle.italic,
          ),
        ),
        if (ready) ...[
          const SizedBox(width: 4),
          const Icon(Icons.check_circle_rounded,
              color: AppColors.success, size: 16),
        ],
      ],
    );
  }
}
