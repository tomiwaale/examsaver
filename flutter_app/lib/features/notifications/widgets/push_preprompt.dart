import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/funnel.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/push_permission.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';

const _lastAskedKey = 'push_preprompt_last_asked';
const _reaskAfter = Duration(days: 7);

/// Asks for push permission at the moment it makes sense: right after the
/// user has finished something, so "remind me tomorrow" means something.
///
/// It used to be asked cold at signup. On the web a "Block" there is
/// permanent — the browser never shows the dialog again — so the one real ask
/// is only spent once the user has said yes to our own sheet first. "Not now"
/// costs nothing; the sheet comes back after [_reaskAfter].
Future<void> maybeShowPushPreprompt(BuildContext context) async {
  try {
    if (await NotificationService.pushPermission() != PushPermission.prompt) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final lastAsked = prefs.getInt(_lastAskedKey);
    if (lastAsked != null &&
        DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(lastAsked),
            ) <
            _reaskAfter) {
      return;
    }
    await prefs.setInt(_lastAskedKey, DateTime.now().millisecondsSinceEpoch);
  } catch (e) {
    debugPrint('[PushPreprompt] skipped: $e');
    return;
  }

  if (!context.mounted) return;
  Funnel.track('push_prompt_shown');

  final accepted = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (_) => const _PrepromptSheet(),
  );

  if (accepted != true) {
    Funnel.track('push_prompt_answered', {'result': 'not_now'});
    return;
  }

  final granted = await NotificationService.requestPermission();
  if (granted) await NotificationService.registerToken();
  Funnel.track(
    'push_prompt_answered',
    {'result': granted ? 'granted' : 'denied'},
  );
}

class _PrepromptSheet extends StatelessWidget {
  const _PrepromptSheet();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: SafeArea(
        top: false,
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
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.local_fire_department_rounded,
                  color: AppColors.primary, size: 26),
            ),
            const SizedBox(height: 16),
            const Text('Keep this going tomorrow?',
                style: AppTextStyles.headingSmall),
            const SizedBox(height: 8),
            Text(
              "We'll send one short reminder a day so your streak doesn't "
              'slip. You can change this any time in Settings.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 24),
            ExamSaverButton(
              label: 'Remind me',
              onTap: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(
                  'Not now',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textMuted),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
