import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../providers/share_provider.dart';

/// Shows a bottom sheet to share a study set with a mutual follower.
///
/// [studySetId] must be the stable DB id from study_sets.id.
Future<void> showShareBottomSheet({
  required BuildContext context,
  required String studySetId,
  required String setType,
  required String materialTitle,
}) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ShareSheet(
      studySetId: studySetId,
      setType: setType,
      materialTitle: materialTitle,
    ),
  );
}

class _ShareSheet extends ConsumerStatefulWidget {
  final String studySetId;
  final String setType;
  final String materialTitle;

  const _ShareSheet({
    required this.studySetId,
    required this.setType,
    required this.materialTitle,
  });

  @override
  ConsumerState<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends ConsumerState<_ShareSheet> {
  final _messageCtrl = TextEditingController();
  String? _selectedUserId;
  bool _sending = false;

  @override
  void dispose() {
    _messageCtrl.dispose();
    super.dispose();
  }

  String get _typeLabel {
    switch (widget.setType) {
      case 'flashcard':  return 'Flashcards';
      case 'mcq':        return 'MCQ Quiz';
      case 'fill_blank': return 'Fill in Blank';
      default:           return 'Summary';
    }
  }

  IconData get _typeIcon {
    switch (widget.setType) {
      case 'flashcard':  return Icons.style_rounded;
      case 'mcq':        return Icons.quiz_rounded;
      case 'fill_blank': return Icons.edit_note_rounded;
      default:           return Icons.summarize_rounded;
    }
  }

  Color get _typeColor {
    switch (widget.setType) {
      case 'flashcard':  return AppColors.primary;
      case 'mcq':        return AppColors.info;
      case 'fill_blank': return AppColors.warning;
      default:           return AppColors.success;
    }
  }

  Future<void> _send() async {
    if (_selectedUserId == null) return;
    setState(() => _sending = true);
    try {
      await sendShare(
        recipientId: _selectedUserId!,
        studySetId: widget.studySetId,
        setType: widget.setType,
        materialTitle: widget.materialTitle,
        message: _messageCtrl.text.trim().isEmpty ? null : _messageCtrl.text.trim(),
      );
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Shared successfully!'),
            backgroundColor: AppColors.success,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to share: $e'),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mutualsAsync = ref.watch(mutualFollowersProvider);
    final bottomPadding = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Handle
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

          // What is being shared
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _typeColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(_typeIcon, color: _typeColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Share $_typeLabel',
                        style: AppTextStyles.headingSmall),
                    Text(widget.materialTitle,
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),
          const Text('SEND TO', style: AppTextStyles.overline),
          const SizedBox(height: 10),

          // Mutual followers list
          mutualsAsync.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
            error: (e, _) => Text('Could not load friends: $e',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.error)),
            data: (mutuals) {
              if (mutuals.isEmpty) {
                return Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded,
                          color: AppColors.textMuted, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'You need mutual followers to share. Follow someone back to unlock sharing.',
                          style: AppTextStyles.bodySmall
                              .copyWith(color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                );
              }

              return SizedBox(
                height: 80,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: mutuals.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (ctx, i) {
                    final u = mutuals[i];
                    final selected = _selectedUserId == u.id;
                    return GestureDetector(
                      onTap: () =>
                          setState(() => _selectedUserId = u.id),
                      child: Column(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selected
                                  ? AppColors.primary
                                  : AppColors.primaryLight
                                      .withValues(alpha: 0.15),
                              border: selected
                                  ? Border.all(
                                      color: AppColors.primary, width: 2)
                                  : null,
                            ),
                            child: Center(
                              child: Text(
                                u.displayName[0].toUpperCase(),
                                style: AppTextStyles.headingSmall.copyWith(
                                  color: selected
                                      ? Colors.white
                                      : AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          SizedBox(
                            width: 56,
                            child: Text(
                              u.displayName.split(' ').first,
                              style: AppTextStyles.caption.copyWith(
                                color: selected
                                    ? AppColors.primary
                                    : AppColors.textSecondary,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                              ),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),

          const SizedBox(height: 20),

          // Optional message
          TextField(
            controller: _messageCtrl,
            maxLines: 2,
            maxLength: 120,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: 'Add a message… (optional)',
              filled: true,
              fillColor: AppColors.surface,
              counterStyle: AppTextStyles.caption,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AppColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AppColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide:
                    const BorderSide(color: AppColors.primary, width: 1.5),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Send button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed:
                  (_selectedUserId == null || _sending) ? null : _send,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                disabledBackgroundColor:
                    AppColors.primary.withValues(alpha: 0.4),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                textStyle: AppTextStyles.buttonText,
              ),
              child: _sending
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Send'),
            ),
          ),
        ],
      ),
    );
  }
}
