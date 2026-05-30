import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';

enum ExamSaverButtonVariant { primary, outline, ghost, accent }

class ExamSaverButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final ExamSaverButtonVariant variant;
  final IconData? icon;
  final bool loading;
  final bool fullWidth;

  const ExamSaverButton({
    super.key,
    required this.label,
    this.onTap,
    this.variant = ExamSaverButtonVariant.primary,
    this.icon,
    this.loading = false,
    this.fullWidth = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDisabled = onTap == null || loading;

    Color bgColor;
    Color fgColor;
    Border? border;

    switch (variant) {
      case ExamSaverButtonVariant.primary:
        bgColor = isDisabled ? AppColors.primary.withValues(alpha: 0.4) : AppColors.primary;
        fgColor = Colors.white;
        break;
      case ExamSaverButtonVariant.accent:
        bgColor = AppColors.accent;
        fgColor = AppColors.textPrimary;
        break;
      case ExamSaverButtonVariant.outline:
        bgColor = Colors.transparent;
        fgColor = AppColors.primary;
        border = Border.all(color: AppColors.primary, width: 1.5);
        break;
      case ExamSaverButtonVariant.ghost:
        bgColor = AppColors.surfaceVariant;
        fgColor = AppColors.textPrimary;
        break;
    }

    Widget content = loading
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              valueColor: AlwaysStoppedAnimation<Color>(fgColor),
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, color: fgColor, size: 20),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: AppTextStyles.buttonText.copyWith(color: fgColor),
              ),
            ],
          );

    return GestureDetector(
      onTap: isDisabled ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: fullWidth ? double.infinity : null,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: border,
        ),
        child: Center(child: content),
      ),
    );
  }
}
