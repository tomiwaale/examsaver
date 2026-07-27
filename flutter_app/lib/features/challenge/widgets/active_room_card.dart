import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/quiz_room_models.dart';

/// A quiz room the user can jump back into — one they host or have already
/// joined that is still in the lobby or running. Its purpose is re-entry after
/// the user left the app without saving the room code or share link. Shown on
/// both the Social inbox and the Home screen.
class ActiveRoomCard extends StatelessWidget {
  final QuizRoom room;

  const ActiveRoomCard({super.key, required this.room});

  @override
  Widget build(BuildContext context) {
    final isLive = room.status == 'active';
    final accent = isLive ? AppColors.success : AppColors.accent;
    final subtitle = isLive
        ? 'Live now · tap to rejoin'
        : 'Waiting in lobby · tap to resume';

    return GestureDetector(
      onTap: () => context.push(
        isLive ? '/room/live/${room.code}' : '/room/lobby/${room.code}',
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accent.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                isLive ? Icons.play_circle_rounded : Icons.hourglass_top_rounded,
                color: accent,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    room.displayTopic,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.labelLarge,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${room.questionCount} questions · ${room.timePerQuestion}s each · code ${room.code}',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: AppTextStyles.bodySmall.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
