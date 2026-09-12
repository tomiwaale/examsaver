import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_styles.dart';

/// The fallback update prompt — shown when Play's own in-app update flow is
/// unavailable (sideloaded build, iOS, or a Play cache that has not caught up).
///
/// Two shapes, one widget. The optional one is a nudge with a way out; the
/// forced one is a wall, because the build behind it is refused service by the
/// server and letting the user dismiss it only hands them a broken app.
class UpdateDialog extends StatelessWidget {
  const UpdateDialog({
    super.key,
    required this.forced,
    required this.onUpdate,
    this.latestVersion,
    this.message,
  });

  /// Whether this build is below the supported floor. Controls every
  /// difference between the two shapes: the copy, the dismiss button, and
  /// whether back closes it.
  final bool forced;

  /// Opens the store listing. Does not close the dialog — on the forced path
  /// there is nothing to come back to, and on the optional path the user may
  /// bounce off the store listing and want the prompt still there.
  final VoidCallback onUpdate;

  /// "1.4.0", for the optional prompt's subtitle. Omitted if unknown.
  final String? latestVersion;

  /// `app_releases.update_message` — what changed, or what is broken.
  final String? message;

  @override
  Widget build(BuildContext context) {
    final body = message?.trim();

    return PopScope(
      // Back must not dismiss a forced update. barrierDismissible alone does
      // not cover the Android back gesture.
      canPop: !forced,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: (forced ? AppColors.warning : AppColors.primary)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                forced
                    ? Icons.system_update_alt_rounded
                    : Icons.rocket_launch_rounded,
                size: 20,
                color: forced ? AppColors.warning : AppColors.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                forced ? 'Update to keep going' : 'A new version is ready',
                style: AppTextStyles.headingSmall,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              body != null && body.isNotEmpty
                  ? body
                  : forced
                      // Says why without blaming the user, and without implying
                      // their data is at risk.
                      ? 'This version of ExamSaver is no longer supported. '
                          'Update from the Play Store to carry on studying — '
                          'your materials and streak are safe.'
                      : 'Update for the latest fixes and improvements.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
            ),
            if (!forced && latestVersion != null && latestVersion!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Version $latestVersion',
                  style: AppTextStyles.bodySmall,
                ),
              ),
          ],
        ),
        actions: [
          if (!forced)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                'Not now',
                style: AppTextStyles.labelLarge
                    .copyWith(color: AppColors.textSecondary),
              ),
            ),
          FilledButton(
            onPressed: onUpdate,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }
}
