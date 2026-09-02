import 'dart:convert';
import 'dart:io'
    if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/router/app_router.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../features/billing/utils/upgrade_guard.dart';
import '../../../features/materials/providers/material_upload_provider.dart';
import '../../../shared/widgets/examsaver_button.dart';

class FirstRunScreen extends ConsumerStatefulWidget {
  const FirstRunScreen({super.key});

  @override
  ConsumerState<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends ConsumerState<FirstRunScreen>
    with TickerProviderStateMixin {
  final _pageController = PageController();
  int _currentPage = 0;

  late final AnimationController _celebCtrl;
  late final Animation<double> _celebFade;
  late final Animation<double> _celebScale;

  @override
  void initState() {
    super.initState();
    _celebCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _celebFade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _celebCtrl, curve: Curves.easeOut),
    );
    _celebScale = Tween<double>(begin: 0.5, end: 1).animate(
      CurvedAnimation(parent: _celebCtrl, curve: Curves.elasticOut),
    );
  }

  @override
  void dispose() {
    _celebCtrl.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int i) {
    _pageController.animateToPage(
      i,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOutCubic,
    );
    setState(() => _currentPage = i);
  }

  Future<void> _skip() async {
    await OnboardingService.markFirstRunCompleted();
    if (mounted) context.go(AppRoutes.home);
  }

  Future<void> _pickAndUpload() async {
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
        'jpeg'
      ],
      withData: kIsWeb,
    );
    if (result == null) return;
    final picked = result.files.single;

    if (kIsWeb) {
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

  Future<void> _showPasteSheet() async {
    final titleCtrl = TextEditingController();
    final textCtrl = TextEditingController();

    await showModalBottomSheet<void>(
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
                controller: titleCtrl,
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
                controller: textCtrl,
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
                    final text = textCtrl.text.trim();
                    if (text.isEmpty) return;
                    final title = titleCtrl.text.trim();
                    Navigator.of(ctx).pop();
                    _uploadPastedText(
                        title.isEmpty ? 'Pasted Text' : title, text);
                  },
                  child: const Text('Upload',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    titleCtrl.dispose();
    textCtrl.dispose();
  }

  Future<void> _uploadPastedText(String title, String text) async {
    if (!mounted) return;
    final allowed = await UpgradeGuard.checkUploadQuota(context, ref);
    if (!allowed) return;

    final notifier = ref.read(materialUploadProvider.notifier);

    // See the note in AddMaterialScreen._uploadPastedText: no temp directory
    // and no real File on web, so the text goes up as bytes instead.
    if (kIsWeb) {
      notifier.uploadBytes(Uint8List.fromList(utf8.encode(text)), '$title.txt');
      return;
    }

    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$title.txt');
    await file.writeAsString(text);
    notifier.uploadFile(file, '$title.txt');
  }

  Future<void> _openStudySet(String? materialId) async {
    await OnboardingService.markFirstRunCompleted();
    ref.read(materialUploadProvider.notifier).reset();
    if (!mounted) return;
    if (materialId != null) {
      context.go('/materials/$materialId?prompt=process');
    } else {
      context.go(AppRoutes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uploadState = ref.watch(materialUploadProvider);

    ref.listen(materialUploadProvider, (prev, next) {
      // Auto-advance to processing page when upload starts
      if (next.isUploading && _currentPage < 2) {
        _goToPage(2);
      }
      // Trigger celebration then navigate
      if (!(prev?.isSuccess ?? false) && next.isSuccess) {
        _celebCtrl.forward();
        Future.delayed(const Duration(milliseconds: 2800), () {
          if (!mounted) return;
          _openStudySet(next.materialId);
        });
      }
      // Paywall — go back to upload page
      if (next.upgradeRequired != null &&
          next.upgradeRequired != prev?.upgradeRequired) {
        final detail = next.upgradeRequired!;
        ref.read(materialUploadProvider.notifier).reset();
        _goToPage(1);
        UpgradeGuard.handleBackendUpgradeError(
          context,
          ref,
          reason: detail['reason'] as String? ?? 'generic',
          message: detail['message'] as String? ?? 'Upgrade required.',
        );
      }
      // Generic error
      if (next.error != null && next.error != prev?.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(next.error!), backgroundColor: AppColors.error),
        );
      }
    });

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _ValuePropPage(
                    onStart: () => _goToPage(1),
                    onSkip: _skip,
                  ),
                  _UploadPage(
                    onPickFile: _pickAndUpload,
                    onPasteText: _showPasteSheet,
                    onSkip: _skip,
                  ),
                  _ProcessingPage(
                    uploadState: uploadState,
                    celebFade: _celebFade,
                    celebScale: _celebScale,
                    onStartStudying: () =>
                        _openStudySet(uploadState.materialId),
                    onRetry: () {
                      ref.read(materialUploadProvider.notifier).reset();
                      _goToPage(1);
                    },
                  ),
                ],
              ),
            ),
            _PageDots(currentPage: _currentPage),
            const SizedBox(height: 28),
          ],
        ),
      ),
    );
  }
}

// ── Page 0: Value Proposition ─────────────────────────────────────────────────

class _ValuePropPage extends StatelessWidget {
  final VoidCallback onStart;
  final VoidCallback onSkip;

  const _ValuePropPage({required this.onStart, required this.onSkip});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onSkip,
              child: Text(
                'Skip',
                style: AppTextStyles.bodyMedium
                    .copyWith(color: AppColors.textMuted),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Hero card
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF2D3186), Color(0xFF1A1D6E)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(28),
              ),
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Image.asset(
                        'assets/images/app-icon-1024.png',
                        width: 72,
                        height: 72,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'ExamSaver',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Turn any document into a complete\nstudy set — in under 60 seconds.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.8),
                      fontSize: 15,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 32),
                  // Flow illustration
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const _FlowStep(
                        icon: Icons.description_outlined,
                        label: 'Your\nNotes',
                        color: Color(0xFF3B82F6),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          color: Colors.white.withValues(alpha: 0.4),
                          size: 18,
                        ),
                      ),
                      const _FlowStep(
                        icon: Icons.auto_awesome_rounded,
                        label: 'AI\nMagic',
                        color: AppColors.accent,
                        isHighlighted: true,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          color: Colors.white.withValues(alpha: 0.4),
                          size: 18,
                        ),
                      ),
                      const _FlowStep(
                        icon: Icons.style_rounded,
                        label: 'Study\nSet',
                        color: Color(0xFF22C55E),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          // Feature row
          const Row(
            children: [
              _FeatureChip(icon: Icons.style_rounded, label: 'Flashcards'),
              SizedBox(width: 8),
              _FeatureChip(icon: Icons.quiz_rounded, label: 'Quizzes'),
              SizedBox(width: 8),
              _FeatureChip(
                  icon: Icons.trending_up_rounded, label: 'Spaced Review'),
            ],
          ),
          const SizedBox(height: 20),
          ExamSaverButton(
            label: 'Upload My First Document',
            onTap: onStart,
          ),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: onSkip,
              child: Text(
                "I'll explore on my own",
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textMuted),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _FlowStep extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool isHighlighted;

  const _FlowStep({
    required this.icon,
    required this.label,
    required this.color,
    this.isHighlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final size = isHighlighted ? 68.0 : 56.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: isHighlighted
                  ? color.withValues(alpha: 0.2)
                  : Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(isHighlighted ? 18 : 14),
              border: isHighlighted
                  ? Border.all(color: color.withValues(alpha: 0.5), width: 1.5)
                  : null,
            ),
            child: Icon(icon,
                color: isHighlighted ? color : color,
                size: isHighlighted ? 30 : 24),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 11,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}

class _FeatureChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _FeatureChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Icon(icon, color: AppColors.primary, size: 18),
            const SizedBox(height: 4),
            Text(
              label,
              style: AppTextStyles.caption.copyWith(
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Page 1: Upload ────────────────────────────────────────────────────────────

class _UploadPage extends StatelessWidget {
  final VoidCallback onPickFile;
  final VoidCallback onPasteText;
  final VoidCallback onSkip;

  const _UploadPage({
    required this.onPickFile,
    required this.onPasteText,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Upload your first\nstudy material',
              style: AppTextStyles.displayMedium),
          const SizedBox(height: 8),
          Text(
            'PDF, PowerPoint, Word, text file, or image. Max 50 MB.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 32),
          _BigUploadOption(
            icon: Icons.upload_file_rounded,
            title: 'Upload a File',
            subtitle:
                'PDF, PPTX, DOCX, TXT, PNG, JPG — choose from your device',
            iconColor: AppColors.primary,
            onTap: onPickFile,
          ),
          const SizedBox(height: 14),
          _BigUploadOption(
            icon: Icons.content_paste_rounded,
            title: 'Paste Text',
            subtitle: 'Copy-paste lecture notes, articles, or anything written',
            iconColor: AppColors.info,
            onTap: onPasteText,
          ),
          const Spacer(),
          Center(
            child: TextButton(
              onPressed: onSkip,
              child: Text(
                'Skip for now',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textMuted),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _BigUploadOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color iconColor;
  final VoidCallback onTap;

  const _BigUploadOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.iconColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border, width: 1.5),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: iconColor, size: 26),
            ),
            const SizedBox(width: 16),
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
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}

// ── Page 2: Processing + Celebration ─────────────────────────────────────────

class _ProcessingPage extends StatelessWidget {
  final MaterialUploadState uploadState;
  final Animation<double> celebFade;
  final Animation<double> celebScale;
  final VoidCallback onStartStudying;
  final VoidCallback onRetry;

  const _ProcessingPage({
    required this.uploadState,
    required this.celebFade,
    required this.celebScale,
    required this.onStartStudying,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            uploadState.isSuccess
                ? 'Study set ready!'
                : uploadState.error != null
                    ? 'Something went wrong'
                    : 'AI is working…',
            style: AppTextStyles.headingLarge,
          ),
          const SizedBox(height: 6),
          Text(
            uploadState.isSuccess
                ? 'Your first study material has been processed.'
                : uploadState.error != null
                    ? 'There was a problem processing your document.'
                    : 'Usually takes under 30 seconds. Hang tight.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 24),
          // Processing progress card
          if (!uploadState.isSuccess) ...[
            _ProcessingCard(
              progress: uploadState.progress,
              statusLabel: uploadState.statusLabel,
              processingStatus: uploadState.processingStatus,
            ),
          ],
          // Error state
          if (uploadState.error != null) ...[
            const SizedBox(height: 16),
            ExamSaverButton(
              label: 'Try Again',
              onTap: onRetry,
            ),
          ],
          const Spacer(),
          // Celebration (fades in when isSuccess)
          AnimatedBuilder(
            animation: celebFade,
            builder: (context, _) {
              return FadeTransition(
                opacity: celebFade,
                child: ScaleTransition(
                  scale: celebScale,
                  child: _CelebrationCard(onStartStudying: onStartStudying),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _ProcessingCard extends StatelessWidget {
  final double progress;
  final String statusLabel;
  final String processingStatus;

  const _ProcessingCard({
    required this.progress,
    required this.statusLabel,
    required this.processingStatus,
  });

  @override
  Widget build(BuildContext context) {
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('AI is reading your notes…',
                        style: AppTextStyles.labelLarge),
                    Text(
                      statusLabel.isEmpty
                          ? 'Preparing your study material…'
                          : statusLabel,
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('PROGRESS', style: AppTextStyles.overline),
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
            ready: textExtractionReady,
          ),
          const SizedBox(height: 10),
          _StatusRow(
            icon: Icons.quiz_rounded,
            label: 'SEARCH INDEX',
            status: searchIndexStatus,
            ready: searchIndexReady,
          ),
          const SizedBox(height: 10),
          _StatusRow(
            icon: Icons.style_rounded,
            label: 'STUDY MODES',
            status: progress >= 1.0 ? 'Choose next' : 'Waiting…',
            ready: progress >= 1.0,
          ),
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
        Text(
          label,
          style: AppTextStyles.labelMedium
              .copyWith(color: AppColors.textSecondary),
        ),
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

class _CelebrationCard extends StatelessWidget {
  final VoidCallback onStartStudying;

  const _CelebrationCard({required this.onStartStudying});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF4B50C8), Color(0xFF2D3186)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.35),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child:
                const Icon(Icons.check_rounded, color: Colors.white, size: 40),
          ),
          const SizedBox(height: 16),
          const Text(
            'Your study set is ready!',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 20,
              letterSpacing: -0.3,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'AI has created flashcards, quizzes, and more from your document.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.8),
              fontSize: 14,
              height: 1.5,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: onStartStudying,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: AppColors.primary,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text(
                'Start Studying',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shared: Page Dots ─────────────────────────────────────────────────────────

class _PageDots extends StatelessWidget {
  final int currentPage;

  const _PageDots({required this.currentPage});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(3, (i) {
        final active = i == currentPage;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: active ? 24 : 8,
          height: 8,
          decoration: BoxDecoration(
            color: active ? AppColors.primary : AppColors.border,
            borderRadius: BorderRadius.circular(4),
          ),
        );
      }),
    );
  }
}
