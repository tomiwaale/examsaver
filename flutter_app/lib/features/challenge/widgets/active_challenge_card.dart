import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/challenge_models.dart';

/// A 1-on-1 challenge the user can jump back into — one they sent that is still
/// waiting, or a match already running. Its purpose is re-entry after the user
/// left the pending or live screen: a challenge is reachable only by its
/// session id, so with no card here it is gone for good. Shown on both the
/// Social inbox and the Home screen, next to [ActiveRoomCard].
class ActiveChallengeCard extends ConsumerWidget {
  final ChallengeSession challenge;

  const ActiveChallengeCard({super.key, required this.challenge});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider);
    final isChallenger = me?.id == challenge.challengerId;
    final otherName = (isChallenger
            ? challenge.opponentName
            : challenge.challengerName) ??
        'Your opponent';

    final isLive = challenge.status == 'active';
    final accent = isLive ? AppColors.success : AppColors.warning;

    final String subtitle;
    final String route;
    if (isLive) {
      subtitle = 'Match in progress · tap to rejoin';
      route = '/challenge/live/${challenge.id}';
    } else if (isChallenger) {
      subtitle = 'Waiting for $otherName to accept';
      route = '/challenge/pending/${challenge.id}';
    } else {
      subtitle = '$otherName challenged you · tap to answer';
      route = '/challenge/invite/${challenge.id}';
    }

    return GestureDetector(
      onTap: () => context.push(route),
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
                isLive ? Icons.bolt_rounded : Icons.hourglass_top_rounded,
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
                    challenge.displayTopic,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.labelLarge,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${challenge.questionCount} questions · '
                    '${challenge.timePerQuestion}s each · vs $otherName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
