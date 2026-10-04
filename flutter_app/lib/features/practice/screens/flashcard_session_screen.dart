import 'dart:async' show unawaited;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/offline/connectivity.dart';
import '../../../core/offline/outbox.dart';
import '../../../core/services/haptic_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../../shared/widgets/math_text.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../achievements/providers/achievements_provider.dart';
import '../../home/providers/home_provider.dart';
import '../providers/study_set_provider.dart';
import '../services/offline_practice.dart';
import '../widgets/session_scaffolds.dart';
import 'quiz_result_screen.dart';

class FlashcardSessionScreen extends ConsumerWidget {
  final GenerateParams params;
  const FlashcardSessionScreen({super.key, required this.params});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionAsync = ref.watch(flashcardSessionProvider(params));

    return sessionAsync.when(
      loading: () => SessionLoadingScaffold(
        message: 'Generating flashcards…',
        stages: kFlashcardLoadingStages,
        subtitle: params.materialTitle,
      ),
      error: (e, _) {
        if (e is UpgradeRequiredException) {
          return _FlashcardUpgradeScaffold(error: e);
        }
        return SessionErrorScaffold(
          message: friendlyError(e,
              context: 'flashcards', action: 'load your flashcards'),
          onRetry: () => ref.invalidate(flashcardSessionProvider(params)),
        );
      },
      data: (session) {
        if (session.deck.isEmpty) {
          return _FlashcardReviewEmptyScaffold(session: session);
        }
        return FlashcardSessionView(
          session: session,
          onReviewsSaved: () =>
              ref.invalidate(flashcardSessionProvider(params)),
          shareConfig: (params.materialTitle == null ||
                  params.materialTitle!.isEmpty ||
                  session.studySetId == null)
              ? null
              : ResultShareConfig(
                  setType: 'flashcard',
                  materialId: params.materialId,
                  studySetId: session.studySetId!,
                  materialTitle: params.materialTitle,
                ),
        );
      },
    );
  }
}

class _FlashcardUpgradeScaffold extends ConsumerWidget {
  final UpgradeRequiredException error;
  const _FlashcardUpgradeScaffold({required this.error});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_rounded,
                  size: 56, color: AppColors.primary),
              const SizedBox(height: 20),
              Text(error.message,
                  textAlign: TextAlign.center, style: AppTextStyles.bodyMedium),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => UpgradeGuard.handleBackendUpgradeError(
                  context,
                  ref,
                  reason: error.reason,
                  message: error.message,
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Upgrade',
                    style: TextStyle(color: Colors.white)),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Go back'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlashcardReviewEmptyScaffold extends ConsumerWidget {
  final FlashcardSession session;

  const _FlashcardReviewEmptyScaffold({required this.session});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hiddenCards = session.hiddenCards;
    final totalCards = session.totalCards;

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
              Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  gradient: AppColors.accentGradient,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.22),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.check_rounded,
                  color: Colors.white,
                  size: 48,
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                'Nothing Due Right Now',
                style: AppTextStyles.headingLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                hiddenCards > 0
                    ? '$hiddenCards ${hiddenCards == 1 ? 'card is' : 'cards are'} scheduled for later. Your spaced repetition queue is clear for now.'
                    : 'You have no flashcards scheduled for review right now.',
                style: AppTextStyles.bodyMedium
                    .copyWith(color: AppColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.schedule_rounded,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$totalCards cards in this deck',
                            style: AppTextStyles.labelLarge,
                          ),
                          Text(
                            'Review mode only shows cards that are due.',
                            style: AppTextStyles.bodySmall
                                .copyWith(color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              ExamSaverButton(
                label: 'Back to Practice',
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Session widget ────────────────────────────────────────────────────────────

/// The card-by-card review UI. Deliberately knows nothing about where its deck
/// came from, so it serves both a single material's set and the cross-material
/// due-review deck.
class FlashcardSessionView extends ConsumerStatefulWidget {
  final FlashcardSession session;

  /// Invalidates whatever provider produced [session]. Called once the user has
  /// rated at least one card, after navigating away.
  final VoidCallback onReviewsSaved;

  /// Null when the deck has no single source to link to — a mixed deck, or a
  /// session with no material title to show.
  final ResultShareConfig? shareConfig;

  const FlashcardSessionView({
    super.key,
    required this.session,
    required this.onReviewsSaved,
    this.shareConfig,
  });

  @override
  ConsumerState<FlashcardSessionView> createState() =>
      _FlashcardSessionViewState();
}

class _FlashcardSessionViewState extends ConsumerState<FlashcardSessionView>
    with SingleTickerProviderStateMixin {
  late final List<FlashcardCard> _deck;
  int _index = 0;
  bool _flipped = false;
  bool _submittingRating = false;
  late AnimationController _flipCtrl;
  late Animation<double> _flipAnim;

  // Rating counters for result screen
  int _again = 0, _hard = 0, _good = 0, _easy = 0;

  // Total unique cards seen (excluding re-queued 'again' cards)
  int _totalRated = 0;

  // Streak before this session — used to detect increments at session end
  int _streakBefore = 0;

  @override
  void initState() {
    super.initState();
    // Copy the shuffled deck — we may append 'again' cards at the end
    _deck = List<FlashcardCard>.from(widget.session.deck);
    _flipCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _flipAnim = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _flipCtrl, curve: Curves.easeInOut),
    );
    _fetchStreakBefore();
  }

  Future<void> _fetchStreakBefore() async {
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;
      final row = await Supabase.instance.client
          .from('profiles')
          .select('streak')
          .eq('id', userId)
          .single();
      if (mounted) _streakBefore = (row['streak'] as int?) ?? 0;
    } catch (_) {}
  }

  @override
  void dispose() {
    _flipCtrl.dispose();
    super.dispose();
  }

  FlashcardCard get _card => _deck[_index];

  /// Once any cards have been rated, their SM-2 schedule in `card_reviews` has
  /// moved into the future, so the cached session deck and the due-count are
  /// stale. These providers aren't autoDispose (the deck is memoised by params
  /// so we don't regenerate on every visit), so we invalidate them explicitly —
  /// otherwise re-entering review mode would surface the very cards just
  /// reviewed. Called after we've navigated away, so no reload flashes here.
  void _refreshAfterReviews() {
    if (_totalRated == 0) return;
    widget.onReviewsSaved();
    ref.invalidate(dueReviewSessionProvider);
    // The home mission card is built from its own due-count query, so without
    // this it keeps advertising the cards that were just cleared.
    ref.invalidate(homeStatsProvider);
  }

  void _flip() {
    if (_flipped) {
      _flipCtrl.reverse();
    } else {
      _flipCtrl.forward();
    }
    setState(() => _flipped = !_flipped);
  }

  Future<void> _rate(String rating) async {
    if (_submittingRating) return;
    HapticService.selection();
    final card = _card;
    setState(() => _submittingRating = true);

    try {
      final review = await queueFlashcardReview(
        studySetId: card.studySetId,
        cardId: card.cardId,
        cardIndex: card.cardIndex,
        rating: rating,
        prevRepetitions: card.repetitions,
        prevEaseFactor: card.easeFactor,
        prevIntervalDays: card.intervalDays,
      );

      switch (rating) {
        case 'again':
          _again++;
          break;
        case 'hard':
          _hard++;
          break;
        case 'good':
          _good++;
          break;
        case 'easy':
          _easy++;
          break;
      }
      _totalRated++;

      // First card reviewed today → cancel the "streak at risk" warning
      NotificationService.cancelStreakAtRisk();

      if (rating == 'again') {
        _deck.add(FlashcardCard(
          cardId: review.cardId,
          cardIndex: review.cardIndex,
          front: card.front,
          back: card.back,
          studySetId: card.studySetId,
          easeFactor: review.easeFactor,
          intervalDays: review.intervalDays,
          repetitions: review.repetitions,
        ));
      }

      final isLast = _index >= _deck.length - 1;

      if (!isLast) {
        setState(() {
          _index++;
          _flipped = false;
          _submittingRating = false;
          _flipCtrl.reset();
        });
      } else {
        if (!mounted) return;
        final container = ProviderScope.containerOf(context, listen: false);
        final onReviewsSaved = widget.onReviewsSaved;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => QuizResultScreen.flashcard(
              ratings: FlashcardRatings(
                again: _again,
                hard: _hard,
                good: _good,
                easy: _easy,
              ),
              shareConfig: widget.shareConfig,
            ),
          ),
        );
        _refreshAfterReviews();
        // Keep the result screen immediate too. Once the durable queue finishes
        // syncing, refresh the due count and streak celebration in the
        // background.
        unawaited(_syncCompletedReviews(container, onReviewsSaved));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'save-review', action: 'save your review')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      // Every exit from here has to give the buttons back. It used to be reset
      // on just two of the paths, so anything that returned or hung in between
      // left the card permanently showing "Saving review…".
      if (mounted && _submittingRating) {
        setState(() => _submittingRating = false);
      }
    }
  }

  Future<void> _syncCompletedReviews(
    ProviderContainer container,
    VoidCallback onReviewsSaved,
  ) async {
    if (!ConnectivityService.isOnline.value) return;
    try {
      await Outbox.drain();
      if (Outbox.countOf(kFlashcardReviewKind) > 0) return;

      onReviewsSaved();
      container.invalidate(dueReviewSessionProvider);
      container.invalidate(homeStatsProvider);

      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;
      final row = await Supabase.instance.client
          .from('profiles')
          .select('streak')
          .eq('id', userId)
          .single()
          .timeout(const Duration(seconds: 8));
      final streakNow = (row['streak'] as int?) ?? 0;
      await NotificationService.onStreakUpdated(
        oldStreak: _streakBefore,
        newStreak: streakNow,
      );
      if (mounted) {
        await checkStreakBadges(streakNow, context: context, ref: ref);
      }
    } catch (_) {
      // Ratings are already safely queued; a missed celebration is harmless.
    }
  }

  @override
  Widget build(BuildContext context) {
    // Progress is based on unique cards rated vs original deck size
    final originalCount = widget.session.deck.length;
    final progress = originalCount == 0
        ? 1.0
        : (_totalRated / originalCount).clamp(0.0, 1.0);

    // How many 'again' cards are still pending in the extended deck
    final againPending = _deck.skip(_index + 1).where((c) {
      // Re-queued cards have the same card id as an earlier card.
      return _deck.take(_index + 1).any((seen) => seen.cardId == c.cardId);
    }).length;

    return PopScope(
      // Leaving part-way through still reviewed some cards — refresh so those
      // no longer show as due next time. Fires after the pop, so no reload flash.
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _refreshAfterReviews();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed:
                _submittingRating ? null : () => Navigator.of(context).pop(),
          ),
          title: const SizedBox.shrink(),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Card ${(_index + 1).clamp(1, _deck.length)} of $originalCount',
                      style: AppTextStyles.labelMedium,
                    ),
                    if (againPending > 0)
                      Text(
                        '$againPending to repeat',
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.again),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              const SizedBox(height: 4),
              // Progress bar — tracks rated cards, not position in extended deck
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: AppColors.surfaceVariant,
                  valueColor: const AlwaysStoppedAnimation(AppColors.accent),
                ),
              ),
              const SizedBox(height: 32),

              // Flashcard (3D flip)
              Expanded(
                flex: 3,
                child: GestureDetector(
                  onTap: _submittingRating ? null : _flip,
                  child: AnimatedBuilder(
                    animation: _flipAnim,
                    builder: (ctx, _) {
                      final angle = _flipAnim.value * math.pi;
                      final isFront = angle < math.pi / 2;
                      return Transform(
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.001)
                          ..rotateX(angle),
                        alignment: Alignment.center,
                        child: Transform(
                          transform: isFront
                              ? Matrix4.identity()
                              : (Matrix4.identity()..rotateX(math.pi)),
                          alignment: Alignment.center,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(28),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      AppColors.primary.withValues(alpha: 0.08),
                                  blurRadius: 24,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: isFront
                                        ? AppColors.primary
                                            .withValues(alpha: 0.1)
                                        : AppColors.success
                                            .withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    isFront ? 'QUESTION' : 'ANSWER',
                                    style: AppTextStyles.overline.copyWith(
                                      color: isFront
                                          ? AppColors.primary
                                          : AppColors.success,
                                      letterSpacing: 1.8,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 24),
                                MathText(
                                  isFront ? _card.front : _card.back,
                                  style: isFront
                                      ? AppTextStyles.headingMedium
                                          .copyWith(fontWeight: FontWeight.w700)
                                      : AppTextStyles.bodyLarge
                                          .copyWith(height: 1.6),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 24),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      isFront
                                          ? Icons.touch_app_outlined
                                          : Icons.check_circle_outline_rounded,
                                      size: 14,
                                      color: AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      _submittingRating
                                          ? 'Saving review…'
                                          : isFront
                                              ? 'Tap to reveal answer'
                                              : 'Now rate yourself',
                                      style: const TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 11),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),

              const SizedBox(height: 28),

              if (_flipped) ...[
                const Text(
                  'HOW WELL DID YOU KNOW THIS?',
                  style: AppTextStyles.overline,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _RatingButton(
                        label: 'AGAIN',
                        sublabel: '< 1 min',
                        icon: Icons.refresh_rounded,
                        color: AppColors.again,
                        onTap: _submittingRating ? null : () => _rate('again'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _RatingButton(
                        label: 'HARD',
                        sublabel: '1 day',
                        icon: Icons.sentiment_neutral_rounded,
                        color: AppColors.hard,
                        onTap: _submittingRating ? null : () => _rate('hard'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _RatingButton(
                        label: 'GOOD',
                        sublabel: '3 days',
                        icon: Icons.sentiment_satisfied_rounded,
                        color: AppColors.good,
                        filled: true,
                        onTap: _submittingRating ? null : () => _rate('good'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _RatingButton(
                        label: 'EASY',
                        sublabel: '7+ days',
                        icon: Icons.sentiment_very_satisfied_rounded,
                        color: AppColors.easy,
                        filled: true,
                        onTap: _submittingRating ? null : () => _rate('easy'),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                ExamSaverButton(
                  label: _submittingRating ? 'Saving…' : 'Flip Card',
                  onTap: _submittingRating ? null : _flip,
                ),
              ],
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Rating button ─────────────────────────────────────────────────────────────

class _RatingButton extends StatelessWidget {
  final String label;
  final String sublabel;
  final IconData icon;
  final Color color;
  final bool filled;
  final VoidCallback? onTap;

  const _RatingButton({
    required this.label,
    required this.sublabel,
    required this.icon,
    required this.color,
    this.filled = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: filled ? color.withValues(alpha: 0.12) : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: filled ? color.withValues(alpha: 0.3) : AppColors.border,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 4),
            Text(
              label,
              style: AppTextStyles.labelSmall
                  .copyWith(color: color, letterSpacing: 0.6),
            ),
            Text(sublabel, style: AppTextStyles.caption),
          ],
        ),
      ),
    );
  }
}
