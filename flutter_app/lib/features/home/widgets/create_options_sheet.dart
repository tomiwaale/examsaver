import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';

/// What the Home "+" offers.
///
/// There are now two ways to start something worth studying from — record it,
/// or bring a file — and the button used to assume the second. A sheet rather
/// than a speed dial because the two need explaining: "Record" on its own does
/// not say that a transcript comes back, and the app already reaches for a
/// bottom sheet everywhere else it offers a choice.
///
/// Recording is listed first because it is the one with a deadline. A lecture
/// starts whether or not you found the button; a PDF will still be there this
/// evening.
Future<void> showCreateOptionsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => const _CreateOptionsSheet(),
  );
}

class _CreateOptionsSheet extends StatelessWidget {
  const _CreateOptionsSheet();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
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
          const SizedBox(height: 24),
          const Text('What are you adding?',
              style: AppTextStyles.headingMedium),
          const SizedBox(height: 16),
          _CreateOption(
            icon: Icons.mic_rounded,
            color: AppColors.primary,
            title: 'Record audio',
            subtitle: 'A lecture or ward round — we transcribe it for you',
            onTap: () {
              // Resolve the router BEFORE popping. `context` here belongs to
              // the sheet, and once it is popped that element is deactivated —
              // looking an ancestor up through it then throws. It survives a
              // fast widget test because the pop animation has not finished
              // unmounting it yet; on a device it is a coin toss.
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              router.push(AppRoutes.recordNote);
            },
          ),
          const SizedBox(height: 10),
          _CreateOption(
            icon: Icons.upload_file_rounded,
            color: AppColors.accent,
            title: 'Add material',
            subtitle: 'A PDF, slides, a photo, typed notes, or a link',
            onTap: () {
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              router.push('/materials/add');
            },
          ),
        ],
      ),
    );
  }
}

/// Same shape as the secondary rows on Home: a tinted icon tile, a title, a
/// line of explanation, a chevron.
class _CreateOption extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _CreateOption({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    return Material(
      color: AppColors.surface,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: AppColors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 20, color: color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: AppTextStyles.labelLarge),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
