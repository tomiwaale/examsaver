/// One line of the transcript.
///
/// Three speakers, three treatments — the distinction is not decoration. A
/// patient's answer is speech and a finding is read off a chart; rendering them
/// the same way invites a student to treat an examination result as something
/// the patient told them.
library;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/case_models.dart';

class CaseTurnBubble extends StatelessWidget {
  final CaseTurn turn;
  const CaseTurnBubble({super.key, required this.turn});

  @override
  Widget build(BuildContext context) {
    if (turn.role == 'system') return _SystemLine(text: turn.content);

    final isStudent = turn.isStudent;
    final isFinding = turn.isFinding;

    return Align(
      alignment: isStudent ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.84,
        ),
        decoration: BoxDecoration(
          color: isStudent
              ? AppColors.primary
              : isFinding
                  ? AppColors.warning.withValues(alpha: 0.10)
                  : AppColors.surface,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(isStudent ? 14 : 4),
            bottomRight: Radius.circular(isStudent ? 4 : 14),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isStudent) ...[
              Text(
                _speaker(turn.role).toUpperCase(),
                style: AppTextStyles.overline.copyWith(
                  color: isFinding ? AppColors.warning : AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Text(
              turn.content,
              style: isFinding
                  // Monospaced, because a finding is a record, not a remark.
                  ? AppTextStyles.bodySmall.copyWith(
                      fontFamily: 'monospace',
                      height: 1.5,
                      color: AppColors.textPrimary,
                    )
                  : AppTextStyles.bodyMedium.copyWith(
                      height: 1.45,
                      color:
                          isStudent ? Colors.white : AppColors.textPrimary,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static String _speaker(String role) => switch (role) {
        'patient' => 'Patient',
        'examiner' => 'Examiner',
        'consultant' => 'Consultant',
        _ => role,
      };
}

/// The scene-setting line and the circuit-breaker nudge. Centred and quiet:
/// nobody said it, so it should not look like speech.
class _SystemLine extends StatelessWidget {
  final String text;
  const _SystemLine({required this.text});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: AppTextStyles.bodySmall
              .copyWith(color: AppColors.textMuted, height: 1.5),
        ),
      );
}

/// Shown while the engine is matching and answering. Never a percentage or a
/// phase name — anything quantitative here would be the answer key.
class TypingBubble extends StatelessWidget {
  const TypingBubble({super.key});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(14),
              topRight: Radius.circular(14),
              bottomLeft: Radius.circular(4),
              bottomRight: Radius.circular(14),
            ),
          ),
          child: SizedBox(
            width: 34,
            height: 8,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(
                3,
                (_) => Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: AppColors.textMuted.withValues(alpha: 0.5),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
