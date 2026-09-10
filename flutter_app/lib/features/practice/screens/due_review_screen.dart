import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/icon_3d.dart';
import '../providers/study_set_provider.dart';
import '../widgets/session_scaffolds.dart';
import 'flashcard_session_screen.dart';

/// Reviews everything the SM-2 schedule says is due, across every deck, in one
/// sitting.
///
/// The per-material session at `/practice/flashcards/:id` answers "study this
/// material"; this answers "clear what's due", which is the question the
/// spaced-repetition schedule actually asks. Before it existed the due count on
/// the Practice tab was a fact with no action attached to it.
class DueReviewScreen extends ConsumerWidget {
  const DueReviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionAsync = ref.watch(dueReviewSessionProvider);

    return sessionAsync.when(
      // No AI call happens here — the cards already exist, this is only
      // reading them back — so there are no generation stages to narrate.
      loading: () => const SessionLoadingScaffold(
        message: 'Gathering your due cards…',
        stages: [],
      ),
      error: (e, _) => SessionErrorScaffold(
        message: friendlyError(e,
            context: 'flashcards', action: 'load your due cards'),
        onRetry: () => ref.invalidate(dueReviewSessionProvider),
      ),
      data: (session) {
        if (session.deck.isEmpty) return const _NothingDueScaffold();
        return FlashcardSessionView(
          session: session,
          onReviewsSaved: () => ref.invalidate(dueReviewSessionProvider),
          // A deck drawn from several sets has no single thing to share.
          shareConfig: null,
        );
      },
    );
  }
}

class _NothingDueScaffold extends StatelessWidget {
  const _NothingDueScaffold();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon3D('clock', size: 96),
              const SizedBox(height: 24),
              const Text(
                'Nothing due right now',
                style: AppTextStyles.headingLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                'Every card you have reviewed is scheduled for a later day. '
                'Open a material to study its deck ahead of time.',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => Navigator.of(context).pop(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('Back to Practice'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
