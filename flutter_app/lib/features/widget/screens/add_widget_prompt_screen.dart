import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/home_widget_bridge.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../home/providers/home_provider.dart';

/// Shown once, the first time a user has an active streak, offering to pin
/// the ExamSaver home-screen widget. Android only — [HomeWidgetBridge]
/// already gates the "should I show this" check to Android, since iOS has no
/// API to trigger a widget add.
class AddWidgetPromptScreen extends ConsumerWidget {
  const AddWidgetPromptScreen({super.key});

  Future<void> _addWidget(BuildContext context) async {
    await HomeWidgetBridge.requestPinAndroidWidget();
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _notNow(BuildContext context) async {
    await HomeWidgetBridge.dismissAddWidgetPrompt();
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final streak = ref.watch(homeStatsProvider).valueOrNull?.streak ?? 0;

    return Container(
      color: AppColors.background,
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppColors.streakFire.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.local_fire_department_rounded,
                color: AppColors.streakFire,
                size: 40,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Build a consistent study habit',
              textAlign: TextAlign.center,
              style: AppTextStyles.headingLarge,
            ),
            const SizedBox(height: 12),
            Text(
              'Add the ExamSaver widget to your home screen to see your '
              'streak and jump into practice anytime.',
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyLarge
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 24),
            const _StatCallout(),
            const SizedBox(height: 32),
            Expanded(child: Center(child: _PhoneMockup(streak: streak))),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: () => _addWidget(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  elevation: 0,
                ),
                child: const Text('Add Widget', style: AppTextStyles.buttonText),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => _notNow(context),
              child: Text(
                'Not now',
                style: AppTextStyles.labelLarge
                    .copyWith(color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The actual conversion hook — a concrete number beats "stay consistent!"
/// platitudes at getting someone to tap Add.
class _StatCallout extends StatelessWidget {
  const _StatCallout();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Text(
            '29%',
            style: TextStyle(
              fontFamily: AppTextStyles.displayFont,
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'more likely to earn an A — students who get exam study '
              'reminders score higher.',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textPrimary, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

/// Illustrative phone frame with a mock home screen showing where the
/// widget lands.
class _PhoneMockup extends StatelessWidget {
  final int streak;
  const _PhoneMockup({required this.streak});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 240,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(36),
        border: Border.all(color: AppColors.border, width: 6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 18,
            margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.local_fire_department_rounded,
                  color: AppColors.streakFire,
                  size: 28,
                ),
                const SizedBox(height: 6),
                Text('$streak', style: AppTextStyles.headingMedium),
                const Text('day streak', style: AppTextStyles.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
