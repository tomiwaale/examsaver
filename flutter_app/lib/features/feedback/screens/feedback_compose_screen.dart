import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/feedback_models.dart';
import '../providers/feedback_provider.dart';

/// The write-and-send half of feedback. The category is already chosen, so the
/// only required field is the message itself.
class FeedbackComposeScreen extends ConsumerStatefulWidget {
  final FeedbackCategory category;

  /// Where in the app the user opened this from. Attached to the submission so
  /// a bug report carries its own context.
  final String? screen;

  const FeedbackComposeScreen({
    super.key,
    required this.category,
    this.screen,
  });

  @override
  ConsumerState<FeedbackComposeScreen> createState() =>
      _FeedbackComposeScreenState();
}

class _FeedbackComposeScreenState extends ConsumerState<FeedbackComposeScreen> {
  final _messageController = TextEditingController();
  final _emailController = TextEditingController();
  bool _sending = false;
  bool _wantsReply = false;

  static const _maxLength = 4000;

  @override
  void initState() {
    super.initState();
    _emailController.text = ref.read(currentUserProvider)?.email ?? '';
    _messageController.addListener(_onMessageChanged);
  }

  @override
  void dispose() {
    _messageController.removeListener(_onMessageChanged);
    _messageController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  // Drives the send button's enabled state and the character counter.
  void _onMessageChanged() => setState(() {});

  bool get _canSend => !_sending && _messageController.text.trim().isNotEmpty;

  Future<void> _send() async {
    if (!_canSend) return;
    setState(() => _sending = true);

    try {
      await ref.read(feedbackRepositoryProvider).submit(
            category: widget.category,
            message: _messageController.text,
            contactEmail: _wantsReply ? _emailController.text : null,
            screen: widget.screen,
          );

      // Refresh the history list so "your feedback" includes this one.
      ref.invalidate(myFeedbackProvider);
      HapticService.lightTap();

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => const _ThankYouDialog(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'submit-feedback', action: 'send your feedback')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final length = _messageController.text.trim().length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('${category.emoji}  Feedback'),
        backgroundColor: AppColors.background,
        elevation: 0,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Text(category.prompt, style: AppTextStyles.headingLarge),
            const SizedBox(height: 8),
            Text(
              category.hint,
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 20),
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                controller: _messageController,
                maxLines: null,
                minLines: 6,
                maxLength: _maxLength,
                enabled: !_sending,
                textCapitalization: TextCapitalization.sentences,
                keyboardType: TextInputType.multiline,
                style: AppTextStyles.bodyMedium,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: 'Type it here…',
                  hintStyle: AppTextStyles.bodyMedium
                      .copyWith(color: AppColors.textMuted),
                  // The counter is noise until the limit is actually in reach.
                  counterText:
                      length > _maxLength - 500 ? '$length / $_maxLength' : '',
                ),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              value: _wantsReply,
              onChanged: _sending
                  ? null
                  : (v) {
                      HapticService.selection();
                      setState(() => _wantsReply = v);
                    },
              contentPadding: EdgeInsets.zero,
              title:
                  const Text('I would like a reply', style: AppTextStyles.bodyMedium),
              subtitle: Text(
                'We will email you back at the address below.',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
              activeThumbColor: category.accent,
            ),
            if (_wantsReply) ...[
              const SizedBox(height: 4),
              TextField(
                controller: _emailController,
                enabled: !_sending,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                style: AppTextStyles.bodyMedium,
                decoration: InputDecoration(
                  labelText: 'Reply-to email',
                  filled: true,
                  fillColor: AppColors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              height: 54,
              child: FilledButton(
                onPressed: _canSend ? _send : null,
                style: FilledButton.styleFrom(
                  backgroundColor: category.accent,
                  disabledBackgroundColor:
                      AppColors.textMuted.withValues(alpha: 0.3),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: _sending
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Send', style: AppTextStyles.buttonText),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'We read every message. Your name, email and app version come '
              'along so we can follow up.',
              textAlign: TextAlign.center,
              style: AppTextStyles.caption.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThankYouDialog extends StatelessWidget {
  const _ThankYouDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('🎉', style: TextStyle(fontSize: 44)),
          const SizedBox(height: 12),
          const Text('Thank you!', style: AppTextStyles.headingMedium),
          const SizedBox(height: 8),
          Text(
            'Your feedback is with the team. It genuinely shapes what we build next.',
            textAlign: TextAlign.center,
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
