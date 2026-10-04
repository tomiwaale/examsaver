import 'dart:convert';
import 'dart:io'
    if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/router/app_router.dart';
import '../../../core/services/funnel.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../features/billing/utils/upgrade_guard.dart';
import '../../../features/materials/providers/material_upload_provider.dart';
import '../../../features/materials/providers/materials_provider.dart';
import '../../../features/practice/providers/saved_quizzes_provider.dart';
import '../../../features/practice/providers/study_set_provider.dart';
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

  /// Starter topics for the quiz page, from the subjects picked in onboarding.
  List<String> _topicIdeas = _defaultTopicIdeas;
  bool _quizLoading = false;
  bool _resumingQuiz = false;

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
    Funnel.track('first_run_viewed');
    _loadTopicIdeas();
    _resumeActiveQuiz();
  }

  /// Onboarding answers live on this device until profile setup copies them
  /// to the profile — so a user who signed up on another device and signed in
  /// here still has them on the server.
  Future<void> _loadTopicIdeas() async {
    var subjects = await OnboardingService.subjects();
    if (subjects.isEmpty) {
      try {
        final userId = Supabase.instance.client.auth.currentUser?.id;
        if (userId != null) {
          final row = await Supabase.instance.client
              .from('profiles')
              .select('study_subjects')
              .eq('id', userId)
              .maybeSingle();
          subjects =
              List<String>.from((row?['study_subjects'] as List?) ?? const []);
        }
      } catch (e) {
        debugPrint('[FirstRun] study_subjects unavailable: $e');
      }
    }
    final ideas = topicIdeasFor(subjects);
    if (mounted && ideas.isNotEmpty) setState(() => _topicIdeas = ideas);
  }

  /// A learner who leaves during the five questions returns to those exact
  /// questions. Re-generating here would add cost and turn a tiny interruption
  /// into a confusing new start.
  Future<void> _resumeActiveQuiz() async {
    final quiz = await OnboardingService.activeFirstQuiz();
    if (!mounted || quiz == null) return;
    setState(() => _resumingQuiz = true);
    Funnel.track('first_run_choice', {'choice': 'resume_quiz'});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.go(
        '/practice/mcq/${quiz.studySetId}',
        extra: GenerateParams(
          materialId: quiz.materialId,
          studySetId: quiz.studySetId,
          materialTitle: quiz.materialTitle,
          ungroundedTopic: quiz.ungroundedTopic,
          isFirstSession: true,
        ),
      );
    });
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

  /// The default first action: a short quiz on a topic, no upload needed.
  /// Five basic questions is about two minutes — enough to finish, earn the
  /// first XP and start a streak before the user has decided anything else.
  Future<void> _startFirstQuiz(String topic) async {
    if (_quizLoading) return;
    Funnel.track('first_run_choice', {'choice': 'topic_quiz'});
    setState(() => _quizLoading = true);

    try {
      final result = await generateTopicQuiz(
        topic: topic,
        count: _firstQuizLength,
        difficulty: 'basic',
        // A brand-new account has nothing to ground on; skip the lookup.
        useMyMaterials: false,
      );
      Funnel.track('first_quiz_generated', {'grounded': result.grounded});
      ref.invalidate(materialsProvider);
      ref.invalidate(savedQuizzesProvider);
      if (!mounted) return;
      context.go(
        '/practice/mcq/${result.setId}',
        extra: GenerateParams(
          materialId: result.materialId,
          studySetId: result.setId,
          materialTitle: topic,
          count: _firstQuizLength,
          ungroundedTopic: !result.grounded,
          isFirstSession: true,
        ),
      );
    } on UpgradeRequiredException catch (e) {
      if (!mounted) return;
      setState(() => _quizLoading = false);
      await UpgradeGuard.handleBackendUpgradeError(
        context,
        ref,
        reason: e.reason,
        message: e.message,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _quizLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'mcq', action: 'build a quiz on that topic')),
          backgroundColor: AppColors.error,
        ),
      );
    }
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
    ref.read(materialUploadProvider.notifier).reset();
    if (!mounted) return;
    if (materialId != null) {
      // An upload is only the setup. Put its value in front of the learner by
      // making a short quiz from their own notes immediately.
      context.go(
        '/practice/mcq/$materialId',
        extra: GenerateParams(
          materialId: materialId,
          materialTitle: 'Your notes',
          count: _firstQuizLength,
          isFirstSession: true,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final uploadState = ref.watch(materialUploadProvider);

    ref.listen(materialUploadProvider, (prev, next) {
      // Auto-advance to processing page when upload starts
      if (next.isUploading && _currentPage < 3) {
        _goToPage(3);
      }
      // Show the ready state; the learner explicitly starts the short quiz
      // from here, so the transition never gets lost in an automatic redirect.
      if (!(prev?.isSuccess ?? false) && next.isSuccess) {
        _celebCtrl.forward();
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
        child: _resumingQuiz
            ? const Center(child: CircularProgressIndicator())
            : Column(
          children: [
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _FirstActionPage(
                    onUpload: () => _goToPage(1),
                    onTopic: () => _goToPage(2),
                  ),
                  _UploadPage(
                    onPickFile: _pickAndUpload,
                    onPasteText: _showPasteSheet,
                    onBack: () => _goToPage(0),
                  ),
                  _FirstQuizPage(
                    topicIdeas: _topicIdeas,
                    loading: _quizLoading,
                    onStart: _startFirstQuiz,
                    onBack: () => _goToPage(0),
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
            const SizedBox(height: 28),
          ],
        ),
      ),
    );
  }
}

// ── Page 0: Choose a first action ────────────────────────────────────────────

class _FirstActionPage extends StatelessWidget {
  final VoidCallback onUpload;
  final VoidCallback onTopic;

  const _FirstActionPage({required this.onUpload, required this.onTopic});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('YOUR FIRST STUDY SESSION', style: AppTextStyles.overline),
          const SizedBox(height: 8),
          const Text('How would you\nlike to start?',
              style: AppTextStyles.displayMedium),
          const SizedBox(height: 8),
          Text(
            'Choose one way to make your first quiz.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 28),
          _BigUploadOption(
            icon: Icons.upload_file_rounded,
            title: 'Use my notes',
            subtitle: 'Upload a document and generate questions from it',
            iconColor: AppColors.primary,
            onTap: onUpload,
          ),
          const SizedBox(height: 14),
          _BigUploadOption(
            icon: Icons.bolt_rounded,
            title: 'Type a topic',
            subtitle: 'Get a short AI-generated quiz without an upload',
            iconColor: AppColors.info,
            onTap: onTopic,
          ),
        ],
      ),
    );
  }
}

// ── Topic quiz ───────────────────────────────────────────────────────────────

const _firstQuizLength = 5;

const _defaultTopicIdeas = [
  'Cell division',
  "Newton's laws of motion",
  'Photosynthesis',
  'Inflation',
];

/// One concrete, well-trodden starting topic per built-in onboarding subject.
/// Specific beats broad here: "Glycolysis" makes a sharper five questions
/// than "Biochemistry".
const _starterTopics = {
  'Anatomy': 'Brachial plexus',
  'Physiology': 'Cardiac cycle',
  'Biochemistry': 'Glycolysis',
  'Pharmacology': 'Autonomic nervous system drugs',
  'Pathology': 'Acute inflammation',
  'Microbiology': 'Bacterial cell structure',
  'Immunology': 'Innate vs adaptive immunity',
  'Histology': 'Epithelial tissue',
  'Embryology': 'Neural tube formation',
  'Medicine': 'Heart failure',
  'Surgery': 'Acute abdomen',
  'Obstetrics & Gynaecology': 'Antenatal care',
  'Paediatrics': 'Developmental milestones',
  'Psychiatry': 'Depression',
  'Community Medicine': 'Principles of epidemiology',
  'Nursing': 'Vital signs',
  'Public Health': 'Levels of disease prevention',
  'Biology': 'Cell division',
  'Calculus': 'Derivatives',
  'Modern History': 'Causes of World War I',
  'Psychology': 'Classical conditioning',
  'Linguistics': 'Phonetics',
  'Organic Chemistry': 'Functional groups',
  'Art History': 'The Renaissance',
  'Computer Science': 'Sorting algorithms',
  'Macroeconomics': 'Inflation',
  'Physics': "Newton's laws of motion",
  'Literature': 'Literary devices',
  'Statistics': 'Probability basics',
};

/// Up to four quiz topics for [subjects]. A subject the user typed in
/// themselves has no starter topic, so the subject itself is the topic.
@visibleForTesting
List<String> topicIdeasFor(List<String> subjects) {
  final ideas = <String>[];
  for (final subject in subjects) {
    final idea = _starterTopics[subject] ?? subject.trim();
    if (idea.isNotEmpty && !ideas.contains(idea)) ideas.add(idea);
    if (ideas.length == 4) break;
  }
  return ideas;
}

class _FirstQuizPage extends StatefulWidget {
  final List<String> topicIdeas;
  final bool loading;
  final ValueChanged<String> onStart;
  final VoidCallback onBack;

  const _FirstQuizPage({
    required this.topicIdeas,
    required this.loading,
    required this.onStart,
    required this.onBack,
  });

  @override
  State<_FirstQuizPage> createState() => _FirstQuizPageState();
}

class _FirstQuizPageState extends State<_FirstQuizPage> {
  final _topicCtrl = TextEditingController();

  /// Index into topicIdeas. Pre-selected so the button works on first sight:
  /// one tap from landing here to answering a question.
  int? _picked = 0;

  @override
  void dispose() {
    _topicCtrl.dispose();
    super.dispose();
  }

  /// Typed text wins over a picked chip.
  String? get _topic {
    final typed = _topicCtrl.text.trim();
    if (typed.length >= 2) return typed;
    final i = _picked;
    if (i == null || i >= widget.topicIdeas.length) return null;
    return widget.topicIdeas[i];
  }

  @override
  Widget build(BuildContext context) {
    final topic = _topic;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('YOUR FIRST 2 MINUTES', style: AppTextStyles.overline),
          const SizedBox(height: 8),
          const Text("Let's start\nyour streak",
              style: AppTextStyles.displayMedium),
          const SizedBox(height: 8),
          Text(
            'A quick $_firstQuizLength-question quiz. No notes needed.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Text(
            'Questions are AI-generated for practice and are not verified '
            'against a specific syllabus. Upload your notes for grounded '
            'questions.',
            style: AppTextStyles.caption.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 28),
          const Text('Pick a topic', style: AppTextStyles.labelMedium),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < widget.topicIdeas.length; i++)
                ChoiceChip(
                  label: Text(widget.topicIdeas[i]),
                  selected: _picked == i && _topicCtrl.text.trim().isEmpty,
                  onSelected: widget.loading
                      ? null
                      : (_) => setState(() {
                            _picked = i;
                            _topicCtrl.clear();
                          }),
                  selectedColor: AppColors.primary,
                  labelStyle: AppTextStyles.labelLarge.copyWith(
                    color: _picked == i && _topicCtrl.text.trim().isEmpty
                        ? Colors.white
                        : AppColors.textPrimary,
                  ),
                  showCheckmark: false,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(32),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _topicCtrl,
            enabled: !widget.loading,
            maxLength: 200, // matches _MAX_TOPIC_LEN on the server
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.go,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              final t = _topic;
              if (t != null) widget.onStart(t);
            },
            decoration: InputDecoration(
              hintText: 'Or type any topic',
              counterText: '',
              prefixIcon: const Icon(Icons.bolt_rounded,
                  color: AppColors.primary, size: 20),
              filled: true,
              fillColor: AppColors.surfaceVariant,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 28),
          ExamSaverButton(
            label: widget.loading ? 'Writing your questions…' : 'Start my quiz',
            onTap: widget.loading || topic == null
                ? null
                : () => widget.onStart(topic),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: widget.loading ? null : widget.onBack,
              child: Text(
                'Back to start options',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Page 1: Upload ────────────────────────────────────────────────────────────

class _UploadPage extends StatelessWidget {
  final VoidCallback onPickFile;
  final VoidCallback onPasteText;
  final VoidCallback onBack;

  const _UploadPage({
    required this.onPickFile,
    required this.onPasteText,
    required this.onBack,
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
              onPressed: onBack,
              child: Text(
                'Back to start options',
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
