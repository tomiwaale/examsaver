import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../materials/providers/materials_provider.dart';
import '../providers/saved_quizzes_provider.dart';
import '../providers/study_set_provider.dart';

/// Type a topic, get a quiz — no upload required.
///
/// The sheet looks ahead as the user types: `previewTopic` costs one embedding
/// call and no quota, so it can tell them *before* they spend a generation
/// whether their own materials cover the topic. That preview is the whole
/// point of the feature — an ungrounded topic quiz is something any chatbot
/// can produce, a quiz drawn from their own lecture notes is not.
Future<void> showTopicQuizSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _TopicQuizSheet(),
  );
}

const _counts = [5, 10, 20];
const _difficulties = ['basic', 'easy', 'medium', 'hard'];

class _TopicQuizSheet extends ConsumerStatefulWidget {
  const _TopicQuizSheet();

  @override
  ConsumerState<_TopicQuizSheet> createState() => _TopicQuizSheetState();
}

class _TopicQuizSheetState extends ConsumerState<_TopicQuizSheet> {
  final _controller = TextEditingController();
  Timer? _debounce;

  TopicPreview? _preview;
  bool _previewLoading = false;

  /// Which topic the current [_preview] describes — guards against a slow
  /// response landing after the user has moved on to a different topic.
  String _previewedTopic = '';

  int _count = 10;
  String _difficulty = 'basic';
  bool _useMyMaterials = true;
  bool _generating = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String get _topic => _controller.text.trim();
  bool get _canGenerate => _topic.length >= 2 && !_generating;

  void _onTopicChanged(String value) {
    setState(() {}); // refresh the button's enabled state
    _debounce?.cancel();

    final topic = value.trim();
    if (topic.length < 3) {
      setState(() {
        _preview = null;
        _previewLoading = false;
        _previewedTopic = '';
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 600), () => _loadPreview(topic));
  }

  Future<void> _loadPreview(String topic) async {
    setState(() => _previewLoading = true);
    try {
      final preview = await previewTopic(topic);
      if (!mounted || _topic != topic) return;
      setState(() {
        _preview = preview;
        _previewedTopic = topic;
        _previewLoading = false;
      });
    } catch (_) {
      // A failed look-ahead must never block the actual quiz — the user just
      // doesn't get the "found in your notes" hint.
      if (!mounted) return;
      setState(() {
        _preview = null;
        _previewLoading = false;
      });
    }
  }

  Future<void> _selectCount(int value) async {
    if (!await UpgradeGuard.checkMcqCount(context, ref, value)) return;
    if (mounted) setState(() => _count = value);
  }

  Future<void> _selectDifficulty(String value) async {
    if (value != 'basic') {
      final allowed = await UpgradeGuard.checkDifficulty(context, ref);
      if (!allowed) return;
    }
    if (mounted) setState(() => _difficulty = value);
  }

  Future<void> _generate() async {
    final topic = _topic;
    if (topic.length < 2) return;

    // Re-checked here, not just on selection: a plan can lapse while the sheet
    // is open, and the backend would then clamp the count without saying so.
    if (!await UpgradeGuard.checkMcqCount(context, ref, _count)) return;
    if (!mounted) return;

    setState(() => _generating = true);

    // Held across the await on purpose. `ref` belongs to this sheet and throws
    // once it is disposed, but the quiz still lands in the database if the
    // user swipes the sheet away mid-generation — the root container outlives
    // them both, so the lists still refresh.
    final container = ProviderScope.containerOf(context, listen: false);

    try {
      final result = await generateTopicQuiz(
        topic: topic,
        count: _count,
        difficulty: _difficulty,
        useMyMaterials: _useMyMaterials,
      );

      // The quiz created a material and a saved quiz — refresh both lists so
      // they're already correct when the user backs out of the session.
      container.invalidate(materialsProvider);
      container.invalidate(savedQuizzesProvider);

      if (!mounted) return;
      // Resolve the router before closing the sheet: popping tears this
      // element down, and looking GoRouter up off a defunct context throws.
      final router = GoRouter.of(context);
      Navigator.of(context).pop();
      router.push(
        '/practice/mcq/${result.setId}',
        extra: GenerateParams(
          materialId: result.materialId,
          studySetId: result.setId,
          materialTitle: topic,
          difficulty: _difficulty,
          count: _count,
          ungroundedTopic: !result.grounded,
        ),
      );
    } on UpgradeRequiredException catch (e) {
      if (!mounted) return;
      setState(() => _generating = false);
      await UpgradeGuard.handleBackendUpgradeError(
        context,
        ref,
        reason: e.reason,
        message: e.message,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _generating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'mcq', action: 'build a quiz on that topic')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only trust the preview if it describes what's currently in the field.
    final preview = _previewedTopic == _topic ? _preview : null;
    final maxCount = ref.watch(planLimitsProvider).mcqPerDoc;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SingleChildScrollView(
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
              const Text('Quiz me on…', style: AppTextStyles.headingSmall),
              const SizedBox(height: 6),
              Text(
                'Any topic. No upload needed.',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),

              TextField(
                controller: _controller,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                maxLength: 200, // matches _MAX_TOPIC_LEN on the server
                enabled: !_generating,
                onChanged: _onTopicChanged,
                onSubmitted: (_) => _canGenerate ? _generate() : null,
                decoration: InputDecoration(
                  hintText: 'e.g. The Krebs cycle',
                  counterText: '',
                  prefixIcon: const Icon(Icons.bolt_rounded,
                      color: AppColors.primary, size: 20),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                ),
              ),
              const SizedBox(height: 14),

              _GroundingCard(
                loading: _previewLoading,
                preview: preview,
                useMyMaterials: _useMyMaterials,
                onSourceChanged: (v) => setState(() => _useMyMaterials = v),
              ),
              const SizedBox(height: 20),

              const Text('Questions', style: AppTextStyles.labelMedium),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final c in _counts) ...[
                    _Chip(
                      label: '$c',
                      selected: _count == c,
                      locked: c > maxCount,
                      onTap: _generating ? null : () => _selectCount(c),
                    ),
                    if (c != _counts.last) const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 18),

              const Text('Difficulty', style: AppTextStyles.labelMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final d in _difficulties)
                    _Chip(
                      label: d == 'basic' ? 'Basic' : _capitalize(d),
                      selected: _difficulty == d,
                      locked: d != 'basic',
                      onTap: _generating ? null : () => _selectDifficulty(d),
                    ),
                ],
              ),
              const SizedBox(height: 24),

              ExamSaverButton(
                label: _generating ? 'Generating…' : 'Generate quiz',
                icon: Icons.auto_awesome_rounded,
                loading: _generating,
                onTap: _canGenerate ? _generate : null,
              ),

              if (preview != null && !preview.isUnlimited) ...[
                const SizedBox(height: 10),
                Center(
                  child: Text(
                    preview.quotaRemaining <= 0
                        ? 'No topic quizzes left this month'
                        : '${preview.quotaRemaining} of ${preview.quotaLimit} '
                            'topic quizzes left this month',
                    style: AppTextStyles.caption.copyWith(
                      color: preview.quotaRemaining <= 0
                          ? AppColors.error
                          : AppColors.textMuted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _capitalize(String s) => s[0].toUpperCase() + s.substring(1);

/// Tells the user whether this quiz will come from their own notes or from
/// general knowledge — and lets them override it either way.
class _GroundingCard extends StatelessWidget {
  final bool loading;
  final TopicPreview? preview;
  final bool useMyMaterials;
  final ValueChanged<bool> onSourceChanged;

  const _GroundingCard({
    required this.loading,
    required this.preview,
    required this.useMyMaterials,
    required this.onSourceChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return _shell(
        color: AppColors.surfaceVariant,
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Text(
              'Checking your materials…',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      );
    }

    final sources = preview?.sources ?? const <GroundingSource>[];
    if (sources.isEmpty) {
      // Nothing to ground against. This is the honest version of the upsell:
      // it states what the quiz will actually be, and why uploading is better.
      return _shell(
        color: AppColors.surfaceVariant,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.public_rounded,
                size: 18, color: AppColors.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                preview == null
                    ? 'Questions come from general knowledge. Upload your notes '
                        'to be quizzed on your own syllabus.'
                    : "Your materials don't cover this yet — questions will come "
                        'from general knowledge.',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    final names = sources.take(2).map((s) => s.title).join(', ');
    final extra = sources.length > 2 ? ' +${sources.length - 2} more' : '';

    return _shell(
      color: AppColors.success.withValues(alpha: 0.10),
      borderColor: AppColors.success.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.menu_book_rounded,
                  size: 18, color: AppColors.success),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Found in $names$extra',
                  style: AppTextStyles.bodySmall.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SourceToggle(
                  label: 'From my notes',
                  selected: useMyMaterials,
                  onTap: () => onSourceChanged(true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _SourceToggle(
                  label: 'General',
                  selected: !useMyMaterials,
                  onTap: () => onSourceChanged(false),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _shell({
    required Color color,
    Color? borderColor,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14),
        border: borderColor == null ? null : Border.all(color: borderColor),
      ),
      child: child,
    );
  }
}

class _SourceToggle extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SourceToggle({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.success : AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.success : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 15,
              color: selected ? Colors.white : AppColors.textMuted,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.caption.copyWith(
                  color: selected ? Colors.white : AppColors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool locked;
  final VoidCallback? onTap;

  const _Chip({
    required this.label,
    required this.selected,
    this.locked = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AppTextStyles.labelMedium.copyWith(
                color: selected ? Colors.white : AppColors.textSecondary,
              ),
            ),
            if (locked && !selected) ...[
              const SizedBox(width: 5),
              const Icon(Icons.lock_rounded, size: 12, color: AppColors.textMuted),
            ],
          ],
        ),
      ),
    );
  }
}
