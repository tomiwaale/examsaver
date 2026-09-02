import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import 'dart:io' if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:permission_handler/permission_handler.dart';
import '../providers/material_upload_provider.dart';
import '../../achievements/models/badge_model.dart';
import '../../achievements/providers/achievements_provider.dart';
import '../../billing/utils/upgrade_guard.dart';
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

  Future<void> _showAddLinkSheet() async {
    if (!mounted) return;
    final allowed = await UpgradeGuard.checkUploadQuota(context, ref);
    if (!allowed) return;
    if (!mounted) return;

    final urlController = TextEditingController();
    final titleController = TextEditingController();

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
              const Text('Add a Link', style: AppTextStyles.headingSmall),
              const SizedBox(height: 4),
              Text(
                'YouTube video, webpage, Google Doc/Slides, or a direct '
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
                  hintText: 'https://…',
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
                    final url = urlController.text.trim();
                    if (url.isEmpty) return;
                    Navigator.of(ctx).pop(true);
                    final title = titleController.text.trim();
                    ref
                        .read(materialUploadProvider.notifier)
                        .uploadUrl(url, title.isEmpty ? url : title);
                  },
                  child: const Text('Add Link',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true) {
      urlController.dispose();
      titleController.dispose();
    }
  }

  /// Voice notes are switched off on every platform while recording is being
  /// fixed — it dead-ends on web (the recorder writes through path_provider and
  /// dart:io, and dart:io is stubbed out in the browser by the conditional
  /// import at the top of this file) and is broken on mobile too.
  ///
  /// The recording flow below is left intact behind this flag: flip it back to
  /// `true` to re-enable the feature, no other change needed.
  static const bool _voiceNotesEnabled = false;

  Future<void> _showVoiceRecordingSheet() async {
    if (!_voiceNotesEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Voice notes are coming soon — upload a file or paste your '
            'notes for now.',
          ),
        ),
      );
      return;
    }

    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Microphone permission is required.')),
        );
      }
      return;
    }

    final recorder = AudioRecorder();
    String? recordedPath;

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _VoiceRecordingSheet(
        recorder: recorder,
        onDone: (path) {
          recordedPath = path;
          Navigator.of(ctx).pop();
        },
      ),
    );

    await recorder.dispose();

    if (recordedPath != null) {
      final file = File(recordedPath!);

      if (!mounted) return;
      final allowed = await UpgradeGuard.checkUploadQuota(context, ref);
      if (!allowed || !mounted) return;

      final sizeOk = await UpgradeGuard.checkFileSize(context, ref, file);
      if (!sizeOk) return;

      final name =
          'Voice Note ${DateTime.now().toString().substring(0, 16)}.m4a';
      ref.read(materialUploadProvider.notifier).uploadFile(file, name);
    }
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
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Transform your raw notes into high-performance study assets.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 28),

            // Upload options
            _UploadOption(
              icon: Icons.upload_file_rounded,
              title: 'Upload File',
              subtitle: 'PDF, PowerPoint, text files, or images.',
              onTap: _pickAndUpload,
            ),
            const SizedBox(height: 12),
            _UploadOption(
              icon: Icons.content_paste_rounded,
              title: 'Paste Text',
              subtitle: 'Copy-paste lecture notes or articles.',
              onTap: _showPasteTextSheet,
            ),
            const SizedBox(height: 12),
            _UploadOption(
              icon: Icons.link_rounded,
              title: 'Add a Link',
              subtitle: 'YouTube, a webpage, Google Docs/Slides, or audio/video.',
              onTap: _showAddLinkSheet,
            ),
            const SizedBox(height: 12),
            // No file to upload — the quiz itself becomes the material, so it
            // lands in this list alongside everything else.
            _UploadOption(
              icon: Icons.bolt_rounded,
              title: 'Start from a Topic',
              subtitle: 'Type a topic and get a quiz in seconds.',
              onTap: () => showTopicQuizSheet(context),
            ),
            const SizedBox(height: 12),
            _UploadOption(
              icon: Icons.mic_rounded,
              title: 'Voice Note',
              subtitle: _voiceNotesEnabled
                  ? 'Record your thoughts or lectures.'
                  : 'Coming soon.',
              onTap: _showVoiceRecordingSheet,
            ),

            const SizedBox(height: 24),

            // Drop zone
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: AppColors.surfaceVariant,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: AppColors.border,
                  width: 1.5,
                  // dashed effect via custom paint in production
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.add_rounded,
                        color: AppColors.primary, size: 28),
                  ),
                  const SizedBox(height: 12),
                  const Text('Drop your study files here',
                      style: TextStyle(color: AppColors.textSecondary)),
                  const SizedBox(height: 4),
                  const Text(
                      'PDF, PPTX, DOCX, TXT, JPEG, PNG, or audio/video (Max 50MB)'),
                  const SizedBox(height: 16),
                  ExamSaverButton(
                    label: 'Browse Files',
                    fullWidth: false,
                    onTap: _pickAndUpload,
                  ),
                ],
              ),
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

class _UploadOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _UploadOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: AppColors.primary, size: 22),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTextStyles.labelLarge),
                  const SizedBox(height: 3),
                  Text(subtitle,
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textSecondary)),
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

// ── Voice Recording Sheet ──────────────────────────────────────────────────────

class _VoiceRecordingSheet extends StatefulWidget {
  final AudioRecorder recorder;
  final void Function(String path) onDone;

  const _VoiceRecordingSheet({required this.recorder, required this.onDone});

  @override
  State<_VoiceRecordingSheet> createState() => _VoiceRecordingSheetState();
}

class _VoiceRecordingSheetState extends State<_VoiceRecordingSheet> {
  bool _isRecording = false;
  Duration _elapsed = Duration.zero;
  late final Stopwatch _stopwatch;

  @override
  void initState() {
    super.initState();
    _stopwatch = Stopwatch();
  }

  @override
  void dispose() {
    _stopwatch.stop();
    super.dispose();
  }

  Future<void> _startRecording() async {
    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await widget.recorder.start(const RecordConfig(), path: path);
    _stopwatch.start();
    setState(() => _isRecording = true);

    // Refresh elapsed display every second
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted || !_isRecording) return false;
      setState(() => _elapsed = _stopwatch.elapsed);
      return true;
    });
  }

  Future<void> _stopAndSend() async {
    _stopwatch.stop();
    final path = await widget.recorder.stop();
    setState(() => _isRecording = false);
    if (path != null) widget.onDone(path);
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 24),
          const Text('Voice Note', style: AppTextStyles.headingSmall),
          const SizedBox(height: 24),
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: _isRecording
                  ? AppColors.error.withValues(alpha: 0.1)
                  : AppColors.primary.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              _isRecording ? Icons.mic_rounded : Icons.mic_none_rounded,
              color: _isRecording ? AppColors.error : AppColors.primary,
              size: 36,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _isRecording ? _formatDuration(_elapsed) : 'Tap to start recording',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 28),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!_isRecording)
                ElevatedButton.icon(
                  onPressed: _startRecording,
                  icon: const Icon(Icons.fiber_manual_record_rounded,
                      color: AppColors.error),
                  label: const Text('Start Recording'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                )
              else
                ElevatedButton.icon(
                  onPressed: _stopAndSend,
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('Stop & Upload'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.error,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
