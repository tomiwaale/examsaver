import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/funnel.dart';
import '../../../core/services/haptic_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../notifications/widgets/push_preprompt.dart';
import '../../social/widgets/share_bottom_sheet.dart';
import '../providers/study_set_provider.dart';
import '../widgets/explain_sheet.dart';
import 'fill_blank_session_screen.dart';
import 'mcq_session_screen.dart';
import '../../../shared/widgets/animated_count.dart';

// ── Data models ───────────────────────────────────────────────────────────────

class McqAnswerResult {
  final String question;
  final List<String> options;
  final int correctIndex;
  final int? userIndex;
  final String? explanation;
  final String? reference;

  const McqAnswerResult({
    required this.question,
    required this.options,
    required this.correctIndex,
    this.userIndex,
    this.explanation,
    this.reference,
  });

  bool get isCorrect => userIndex != null && userIndex == correctIndex;
}

class FlashcardRatings {
  final int again;
  final int hard;
  final int good;
  final int easy;

  const FlashcardRatings({
    required this.again,
    required this.hard,
    required this.good,
    required this.easy,
  });

  int get total => again + hard + good + easy;
}

enum _QuizType { mcq, fillBlank, flashcard }

class ResultShareConfig {
  final String setType;
  final String materialId;
  final String? studySetId;
  final String? materialTitle;

  const ResultShareConfig({
    required this.setType,
    required this.materialId,
    this.studySetId,
    this.materialTitle,
  });
}

// ── Screen ────────────────────────────────────────────────────────────────────

class QuizResultScreen extends ConsumerStatefulWidget {
  final _QuizType _type;
  final int score;
  final int total;
  final List<McqAnswerResult>? mcqResults;
  final FlashcardRatings? flashcardRatings;
  final ResultShareConfig? shareConfig;

  /// Quiz came from a typed topic the user's materials didn't cover. Topic
  /// quizzes are the on-ramp, not the destination, so an ungrounded one
  /// ends by pointing back at uploading.
  final bool ungroundedTopic;

  /// True only for the required five-question session after sign-up. This is
  /// deliberately completed on this screen, never when questions are merely
  /// generated, so activation represents a learner seeing real value.
  final bool isFirstSession;

  const QuizResultScreen.mcq({
    super.key,
    required this.score,
    required this.total,
    this.mcqResults,
    this.shareConfig,
    this.ungroundedTopic = false,
    this.isFirstSession = false,
  })  : _type = _QuizType.mcq,
        flashcardRatings = null;

  const QuizResultScreen.fillBlank({
    super.key,
    required this.score,
    required this.total,
    this.shareConfig,
    this.isFirstSession = false,
  })  : _type = _QuizType.fillBlank,
        ungroundedTopic = false,
        mcqResults = null,
        flashcardRatings = null;

  const QuizResultScreen.flashcard({
    super.key,
    required FlashcardRatings ratings,
    this.shareConfig,
    this.isFirstSession = false,
  })  : _type = _QuizType.flashcard,
        ungroundedTopic = false,
        score = 0,
        total = 0,
        mcqResults = null,
        flashcardRatings = ratings;

  double get _pct => total > 0 ? score / total : 0;

  /// Performance ratio used to pick the completion haptic. Flashcards have no
  /// score, so derive it from how many cards the user rated good/easy.
  double get _hapticPct {
    final r = flashcardRatings;
    if (_type == _QuizType.flashcard && r != null) {
      final rated = r.again + r.hard + r.good + r.easy;
      return rated > 0 ? (r.good + r.easy) / rated : 1.0;
    }
    return _pct;
  }

  String get _grade {
    if (_pct >= 0.9) return 'A+';
    if (_pct >= 0.8) return 'A';
    if (_pct >= 0.7) return 'B';
    if (_pct >= 0.6) return 'C';
    if (_pct >= 0.5) return 'D';
    return 'F';
  }

  String get _message {
    if (_pct >= 0.9) return 'Outstanding! 🏆';
    if (_pct >= 0.8) return 'Great work! 🎉';
    if (_pct >= 0.7) return 'Good job! 👍';
    if (_pct >= 0.6) return 'Not bad — keep going! 💪';
    if (_pct >= 0.5) return 'Almost there! 🤔';
    return 'Keep practicing! 📚';
  }

  Color get _gradeColor {
    if (_pct >= 0.8) return AppColors.success;
    if (_pct >= 0.6) return AppColors.warning;
    return AppColors.error;
  }

  String get _title {
    switch (_type) {
      case _QuizType.mcq:
        return 'Quiz Complete!';
      case _QuizType.fillBlank:
        return 'Fill-in Complete!';
      case _QuizType.flashcard:
        return 'Session Complete!';
    }
  }

  @override
  ConsumerState<QuizResultScreen> createState() => _QuizResultScreenState();
}

// ── State ─────────────────────────────────────────────────────────────────────

class _QuizResultScreenState extends ConsumerState<QuizResultScreen>
    with TickerProviderStateMixin {
  late final AnimationController _enterCtrl;
  late final AnimationController _confettiCtrl;
  late final AnimationController _nudgeCtrl;
  late final AnimationController _pulseCtrl;
  late final Animation<double> _scoreScale;
  late final Animation<double> _fadeIn;
  late final Animation<Offset> _nudgeSlide;
  late final Animation<double> _nudgeFade;
  late final Animation<double> _pulse;

  final List<_Particle> _particles = [];

  static const _confettiColors = [
    Color(0xFFFF6B6B),
    Color(0xFFFFD93D),
    Color(0xFF6BCF7F),
    Color(0xFF4ECDC4),
    Color(0xFF9B5DE5),
    Color(0xFFFF9F1C),
    Color(0xFFE91E8C),
    Color(0xFF2EC4B6),
  ];

  @override
  void initState() {
    super.initState();

    // Celebratory buzz scaled to performance — the reward for finishing.
    HapticService.quizComplete(widget._hapticPct);

    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );

    _confettiCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );

    // Challenge nudge slides up from below after enter animation settles
    _nudgeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
    );

    // Continuous pulse on the CTA button (repeats)
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    // Bounce: scale up → overshoot → settle
    _scoreScale = TweenSequence([
      TweenSequenceItem(
          tween: Tween(begin: 0.0, end: 1.18)
              .chain(CurveTween(curve: Curves.easeOut)),
          weight: 55),
      TweenSequenceItem(
          tween: Tween(begin: 1.18, end: 0.93)
              .chain(CurveTween(curve: Curves.easeInOut)),
          weight: 25),
      TweenSequenceItem(
          tween: Tween(begin: 0.93, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOut)),
          weight: 20),
    ]).animate(_enterCtrl);

    _fadeIn = CurvedAnimation(parent: _enterCtrl, curve: Curves.easeIn);

    _nudgeSlide = Tween<Offset>(
      begin: const Offset(0, 0.45),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _nudgeCtrl, curve: Curves.easeOutCubic));

    _nudgeFade = CurvedAnimation(parent: _nudgeCtrl, curve: Curves.easeIn);

    // Subtle scale pulse: 1.0 → 1.025 → 1.0
    _pulse = Tween<double>(begin: 1.0, end: 1.025).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );

    // Spawn confetti only for A / A+
    if (widget._pct >= 0.8) {
      final rng = Random();
      for (int i = 0; i < 65; i++) {
        _particles.add(_Particle(
          x: rng.nextDouble(),
          startY: -0.05 - rng.nextDouble() * 0.35,
          color: _confettiColors[rng.nextInt(_confettiColors.length)],
          size: 6.0 + rng.nextDouble() * 6.0,
          speed: 0.35 + rng.nextDouble() * 0.65,
          sway: (rng.nextDouble() - 0.5) * 0.18,
          swayFreq: 2.0 + rng.nextDouble() * 3.0,
          rotation: rng.nextDouble() * pi,
          isCircle: rng.nextBool(),
        ));
      }
    }

    _enterCtrl.forward();

    if (widget.isFirstSession) {
      _completeFirstSession();
    }

    if (_particles.isNotEmpty) {
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted) _confettiCtrl.forward();
      });
    }

    // Nudge slides in after main content settles
    Future.delayed(const Duration(milliseconds: 620), () {
      if (mounted) _nudgeCtrl.forward();
    });

    // Haptic + push notification on first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService.onQuizComplete(
        pct: widget._pct,
        materialTitle: widget.shareConfig?.materialTitle,
      );
      Funnel.trackOnce('quiz_completed', {'type': widget._type.name});
    });

    // Finishing something is the moment a daily reminder makes sense — let
    // the score land first, then offer it (no-op unless still undecided).
    Future.delayed(const Duration(milliseconds: 1800), () {
      if (mounted) maybeShowPushPreprompt(context);
    });
  }

  void _completeFirstSession() {
    () async {
      await OnboardingService.markFirstRunCompleted();
      Funnel.trackOnce('quiz_completed', {'type': 'first_session'});
    }();
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    _confettiCtrl.dispose();
    _nudgeCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          FadeTransition(
            opacity: _fadeIn,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: _buildHeader(context)),
                if (widget._type != _QuizType.flashcard) ...[
                  SliverToBoxAdapter(child: _buildStatsRow()),
                  if (widget.mcqResults != null) ...[
                    SliverToBoxAdapter(child: _buildReviewHeader()),
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (ctx, i) => _buildReviewItem(widget.mcqResults![i], i),
                        childCount: widget.mcqResults!.length,
                      ),
                    ),
                  ],
                ] else
                  SliverToBoxAdapter(child: _buildFlashcardStats()),
                if (widget.ungroundedTopic)
                  const SliverToBoxAdapter(child: _UploadNudgeBanner()),
                SliverToBoxAdapter(child: _buildActions(context)),
                const SliverToBoxAdapter(child: SizedBox(height: 40)),
              ],
            ),
          ),
          // Confetti overlay — ignores all pointer events
          if (_particles.isNotEmpty)
            AnimatedBuilder(
              animation: _confettiCtrl,
              builder: (context, _) => IgnorePointer(
                child: CustomPaint(
                  painter: _ConfettiPainter(
                    particles: _particles,
                    progress: _confettiCtrl.value,
                  ),
                  size: Size.infinite,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── Header ──────────────────────────────────────────────────────────────────

  Widget _buildHeader(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(36)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 44),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget._title,
                style: AppTextStyles.headingLarge
                    .copyWith(color: Colors.white, fontSize: 26),
              ),
              const SizedBox(height: 36),
              if (widget._type != _QuizType.flashcard) ...[
                // Bouncing score circle
                AnimatedBuilder(
                  animation: _scoreScale,
                  builder: (_, child) =>
                      Transform.scale(scale: _scoreScale.value, child: child),
                  child: _ScoreCircle(
                    score: widget.score,
                    total: widget.total,
                    percentage: widget._pct,
                    gradeColor: widget._gradeColor,
                  ),
                ),
                const SizedBox(height: 22),
                // Grade pill
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(24),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: widget._gradeColor,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          widget._grade,
                          style: AppTextStyles.labelLarge.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        widget._message,
                        style: AppTextStyles.labelLarge
                            .copyWith(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                // Flashcard icon — bounces too
                AnimatedBuilder(
                  animation: _scoreScale,
                  builder: (_, child) =>
                      Transform.scale(scale: _scoreScale.value, child: child),
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.style_rounded,
                        size: 48, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '${widget.flashcardRatings!.total} cards reviewed',
                  style: AppTextStyles.bodyLarge.copyWith(
                      color: Colors.white, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Next review scheduled based on your ratings',
                  style:
                      AppTextStyles.bodySmall.copyWith(color: Colors.white70),
                ),
              ],
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  // ── Stats row (MCQ / fill-blank) ─────────────────────────────────────────

  Widget _buildStatsRow() {
    final wrong = widget.total - widget.score;
    final accuracy =
        widget.total > 0 ? (widget.score / widget.total * 100).round() : 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
      child: Row(
        children: [
          _StatCard(
            value: widget.score,
            label: 'Correct',
            color: AppColors.success,
            icon: Icons.check_circle_rounded,
          ),
          const SizedBox(width: 12),
          _StatCard(
            value: wrong,
            label: 'Wrong',
            color: AppColors.error,
            icon: Icons.cancel_rounded,
          ),
          const SizedBox(width: 12),
          _StatCard(
            value: accuracy,
            format: (v) => '${v.round()}%',
            label: 'Accuracy',
            color: AppColors.info,
            icon: Icons.bar_chart_rounded,
          ),
        ],
      ),
    );
  }

  // ── Flashcard rating stats ────────────────────────────────────────────────

  Widget _buildFlashcardStats() {
    final r = widget.flashcardRatings!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('YOUR RATINGS', style: AppTextStyles.overline),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _RatingStatCard(
                  label: 'AGAIN',
                  count: r.again,
                  color: AppColors.again,
                  icon: Icons.refresh_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _RatingStatCard(
                  label: 'HARD',
                  count: r.hard,
                  color: AppColors.hard,
                  icon: Icons.sentiment_neutral_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _RatingStatCard(
                  label: 'GOOD',
                  count: r.good,
                  color: AppColors.good,
                  icon: Icons.sentiment_satisfied_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _RatingStatCard(
                  label: 'EASY',
                  count: r.easy,
                  color: AppColors.easy,
                  icon: Icons.sentiment_very_satisfied_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.info.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.info.withValues(alpha: 0.2)),
            ),
            child: Row(
              children: [
                const Icon(Icons.schedule_rounded,
                    color: AppColors.info, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Cards rated "Again" will appear in under a minute. '
                    '"Good" and "Easy" cards are scheduled for 3–7 days.',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.info, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Question review (MCQ) ─────────────────────────────────────────────────

  Widget _buildReviewHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 10),
      child: Row(
        children: [
          const Text('QUESTION REVIEW', style: AppTextStyles.overline),
          const Spacer(),
          Text('${widget.mcqResults!.length} questions',
              style: AppTextStyles.caption),
        ],
      ),
    );
  }

  Widget _buildReviewItem(McqAnswerResult result, int index) {
    final borderColor = result.isCorrect
        ? AppColors.success.withValues(alpha: 0.3)
        : AppColors.error.withValues(alpha: 0.3);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 26,
                  height: 26,
                  margin: const EdgeInsets.only(top: 1),
                  decoration: BoxDecoration(
                    color: result.isCorrect
                        ? AppColors.success.withValues(alpha: 0.12)
                        : AppColors.error.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    result.isCorrect
                        ? Icons.check_rounded
                        : Icons.close_rounded,
                    size: 14,
                    color:
                        result.isCorrect ? AppColors.success : AppColors.error,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Q${index + 1}. ${result.question}',
                    style: AppTextStyles.bodyMedium
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (!result.isCorrect) ...[
              const SizedBox(height: 12),
              _AnswerRow(
                label: 'Correct answer',
                text: result.options[result.correctIndex],
                color: AppColors.success,
                icon: Icons.check_circle_outline_rounded,
              ),
              if (result.userIndex != null) ...[
                const SizedBox(height: 6),
                _AnswerRow(
                  label: 'Your answer',
                  text: result.options[result.userIndex!],
                  color: AppColors.error,
                  icon: Icons.cancel_outlined,
                ),
              ],
            ],
            if (result.explanation != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.info.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.lightbulb_outline_rounded,
                        color: AppColors.info, size: 14),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        result.explanation!,
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.info, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (result.reference != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.format_quote_rounded,
                        color: AppColors.textSecondary, size: 14),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        result.reference!,
                        style: AppTextStyles.bodySmall.copyWith(
                          color: AppColors.textSecondary,
                          fontStyle: FontStyle.italic,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // Highest-intent moment in the app: they just got this wrong and
            // the question text names exactly what they misunderstood.
            if (!result.isCorrect) ...[
              const SizedBox(height: 12),
              _ExplainChip(
                onTap: () => showExplainSheet(
                  context,
                  concept: result.question,
                  materialId: widget.shareConfig?.materialId,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  /// A saved quiz can be taken again immediately — same questions, fresh
  /// answers, recorded as a new attempt. Flashcards are excluded: their decks
  /// are scheduled by SM-2 rather than replayed.
  bool get _canRetake {
    final config = widget.shareConfig;
    return config != null &&
        config.studySetId != null &&
        widget._type != _QuizType.flashcard;
  }

  void _retake(BuildContext context) {
    final config = widget.shareConfig!;
    final params = GenerateParams(
      materialId: config.materialId,
      studySetId: config.studySetId,
      materialTitle: config.materialTitle,
    );

    // Replaces the result screen, so "Done" after the retake returns to
    // wherever the first attempt was launched from.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => widget._type == _QuizType.mcq
            ? McqSessionScreen(params: params)
            : FillBlankSessionScreen(params: params),
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    final config = widget.shareConfig;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
      child: Column(
        children: [
          if (config != null) ...[
            // Challenge nudge — slides up after main content settles
            SlideTransition(
              position: _nudgeSlide,
              child: FadeTransition(
                opacity: _nudgeFade,
                child: _ChallengeNudgeBanner(
                  pct: widget._pct,
                  isFlashcard: widget._type == _QuizType.flashcard,
                  materialTitle: config.materialTitle,
                  pulse: _pulse,
                  onChallenge: () => _openChallengeRoom(context),
                  onShare: () => _openShareSheet(context),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (_canRetake) ...[
            ExamSaverButton(
              label: 'Retake this quiz',
              variant: ExamSaverButtonVariant.primary,
              onTap: () => _retake(context),
            ),
            const SizedBox(height: 10),
          ],
          if (widget.isFirstSession) ...[
            _FirstSessionCompleteCard(
              score: widget.score,
              total: widget.total,
            ),
            const SizedBox(height: 14),
          ],
          ExamSaverButton(
            label: widget.isFirstSession ? 'Go to Home' : 'Done',
            variant: config != null || _canRetake
                ? ExamSaverButtonVariant.outline
                : ExamSaverButtonVariant.primary,
            onTap: () => widget.isFirstSession
                ? context.go(AppRoutes.home)
                : Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  // Opens the room setup screen with the material pre-filled
  Future<void> _openChallengeRoom(BuildContext context) async {
    if (!await UpgradeGuard.checkShare(context, ref) || !context.mounted) {
      return;
    }
    final config = widget.shareConfig;
    if (config == null) return;

    // Pin MCQ challenges to the quiz just taken so friends face the exact
    // same questions rather than a regeneration from the material.
    final pinSet = config.setType == 'mcq' && config.studySetId != null;
    context.push(
      '/room/setup'
      '?materialId=${config.materialId}'
      '&materialTitle=${Uri.encodeComponent(config.materialTitle ?? '')}'
      '${pinSet ? '&studySetId=${config.studySetId}' : ''}',
    );
  }

  // Opens the share sheet in plain "share" mode
  Future<void> _openShareSheet(BuildContext context) async {
    final config = widget.shareConfig;
    if (config == null) return;

    if (!await UpgradeGuard.checkShare(context, ref) || !context.mounted) {
      return;
    }

    final studySetId = config.studySetId ?? await _resolveStudySetId(config);
    if (!context.mounted) return;
    final materialTitle = config.materialTitle;
    if (studySetId == null || materialTitle == null || materialTitle.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This set is not ready to share yet.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await showShareBottomSheet(
      context: context,
      studySetId: studySetId,
      setType: config.setType,
      materialTitle: materialTitle,
      materialId: config.materialId,
      initialShareKind: 'share',
    );
  }

  Future<String?> _resolveStudySetId(ResultShareConfig config) async {
    if (config.materialId.isEmpty) return null;
    // Newest set wins — a material can hold many saved quizzes of one type.
    final rows = await Supabase.instance.client
        .from('study_sets')
        .select('id')
        .eq('material_id', config.materialId)
        .eq('type', config.setType)
        .order('created_at', ascending: false)
        .limit(1);
    final list = rows as List;
    return list.isEmpty ? null : (list.first as Map)['id'] as String;
  }
}

// ── Challenge nudge ───────────────────────────────────────────────────────────

class _FirstSessionCompleteCard extends StatelessWidget {
  final int score;
  final int total;

  const _FirstSessionCompleteCard({
    required this.score,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
      ),
      child: Column(
        children: [
          const Icon(Icons.celebration_rounded,
              color: AppColors.primary, size: 32),
          const SizedBox(height: 12),
          const Text('Your first session is complete!',
              style: AppTextStyles.labelMedium, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(
            'You scored $score out of $total. Keep practising to build your confidence.',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _ChallengeNudgeBanner extends StatelessWidget {
  final double pct;
  final bool isFlashcard;
  final String? materialTitle;
  final Animation<double> pulse;
  final VoidCallback onChallenge;
  final VoidCallback onShare;

  const _ChallengeNudgeBanner({
    required this.pct,
    required this.isFlashcard,
    required this.materialTitle,
    required this.pulse,
    required this.onChallenge,
    required this.onShare,
  });

  String get _headline {
    if (isFlashcard) return 'Challenge a friend on this!';
    final pctStr = '${(pct * 100).round()}%';
    if (pct >= 0.9) return 'You scored $pctStr — dare someone to match that 🏆';
    if (pct >= 0.8) return 'Strong score! Can any friend beat $pctStr? 🔥';
    if (pct >= 0.7) return 'Not bad! Think a friend can top $pctStr? 💪';
    if (pct >= 0.5) return 'How do your friends score on this? 🤔';
    return 'Practice together?';
  }

  String get _subtext {
    if (isFlashcard) {
      return 'Turn it into a live quiz — see who masters it faster.';
    }
    if (pct >= 0.7) return 'Send them a live challenge and find out right now.';
    if (pct >= 0.5) {
      return 'Send a challenge — competition makes studying stick.';
    }
    return 'Challenge a friend and tackle this material side by side.';
  }

  String get _ctaLabel {
    if (pct < 0.5 && !isFlashcard) return 'Study Together';
    return 'Challenge a Friend';
  }

  List<Color> get _gradientColors {
    if (isFlashcard || pct >= 0.7) {
      if (pct >= 0.9) return [const Color(0xFFFF6B35), const Color(0xFFFF9500)];
      if (pct >= 0.8) return [const Color(0xFFFF8C00), const Color(0xFFE65100)];
      return [AppColors.primaryLight, AppColors.primary];
    }
    if (pct >= 0.5) return [AppColors.primary, AppColors.primaryDark];
    return [AppColors.info, const Color(0xFF1D4ED8)];
  }

  IconData get _icon {
    if (pct >= 0.9) return Icons.emoji_events_rounded;
    if (pct >= 0.8) return Icons.local_fire_department_rounded;
    if (pct >= 0.7) return Icons.sports_score_rounded;
    if (isFlashcard) return Icons.bolt_rounded;
    return Icons.groups_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: _gradientColors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: _gradientColors.last.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Icon + headline
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(_icon, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _headline,
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _subtext,
                        style: AppTextStyles.bodySmall.copyWith(
                          color: Colors.white.withValues(alpha: 0.82),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Pulsing CTA button
            AnimatedBuilder(
              animation: pulse,
              builder: (_, child) =>
                  Transform.scale(scale: pulse.value, child: child),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: onChallenge,
                  icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                  label: Text(_ctaLabel),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _gradientColors.first,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: AppTextStyles.buttonText,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Secondary: share link
            Center(
              child: GestureDetector(
                onTap: onShare,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.ios_share_rounded,
                      size: 13,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Share this set instead',
                      style: AppTextStyles.bodySmall.copyWith(
                        color: Colors.white.withValues(alpha: 0.75),
                        decoration: TextDecoration.underline,
                        decorationColor: Colors.white.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Confetti ──────────────────────────────────────────────────────────────────

class _Particle {
  final double x;
  final double startY;
  final Color color;
  final double size;
  final double speed;
  final double sway;
  final double swayFreq;
  final double rotation;
  final bool isCircle;

  const _Particle({
    required this.x,
    required this.startY,
    required this.color,
    required this.size,
    required this.speed,
    required this.sway,
    required this.swayFreq,
    required this.rotation,
    required this.isCircle,
  });
}

class _ConfettiPainter extends CustomPainter {
  final List<_Particle> particles;
  final double progress;

  const _ConfettiPainter({
    required this.particles,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;

    for (final p in particles) {
      final t = (progress * p.speed).clamp(0.0, 1.0);
      final y = (p.startY + t * 1.4) * size.height;
      final x = (p.x + sin(t * p.swayFreq * pi) * p.sway) * size.width;
      final opacity = (1.0 - t * 0.85).clamp(0.0, 1.0);

      if (y > size.height || opacity <= 0) continue;

      paint.color = p.color.withValues(alpha: opacity);

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.rotation + t * pi * 2.5);

      if (p.isCircle) {
        canvas.drawCircle(Offset.zero, p.size / 2, paint);
      } else {
        canvas.drawRect(
          Rect.fromCenter(
              center: Offset.zero, width: p.size, height: p.size * 0.55),
          paint,
        );
      }

      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

// ── Helper widgets ────────────────────────────────────────────────────────────

class _ScoreCircle extends StatelessWidget {
  final int score;
  final int total;
  final double percentage;
  final Color gradeColor;

  const _ScoreCircle({
    required this.score,
    required this.total,
    required this.percentage,
    required this.gradeColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 136,
      height: 136,
      child: AnimatedValue(
        // 0 → 1 drives everything below, so the ring sweep, the score and the
        // percentage all land on the same frame.
        value: 1,
        duration: const Duration(milliseconds: 1100),
        builder: (context, t) => Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 136,
              height: 136,
              child: CircularProgressIndicator(
                value: percentage * t,
                strokeWidth: 9,
                backgroundColor: Colors.white.withValues(alpha: 0.2),
                valueColor: AlwaysStoppedAnimation(gradeColor),
                strokeCap: StrokeCap.round,
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RichText(
                  text: TextSpan(
                    children: [
                      TextSpan(
                        text: '${(score * t).round()}',
                        style: AppTextStyles.displayLarge.copyWith(
                          color: Colors.white,
                          fontSize: 44,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      TextSpan(
                        text: '/$total',
                        style: AppTextStyles.headingMedium.copyWith(
                          color: Colors.white70,
                          fontSize: 20,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '${(percentage * t * 100).round()}%',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: Colors.white60, fontSize: 12),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final num value;
  final String label;
  final Color color;
  final IconData icon;

  /// Renders the in-flight value; defaults to a rounded integer.
  final String Function(num)? format;

  const _StatCard({
    required this.value,
    this.format,
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: 0.22)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 8),
            AnimatedCount(
              value: value,
              format: format ?? (v) => '${v.round()}',
              style: AppTextStyles.headingMedium.copyWith(color: color),
            ),
            const SizedBox(height: 3),
            Text(label, style: AppTextStyles.caption),
          ],
        ),
      ),
    );
  }
}

class _RatingStatCard extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final IconData icon;

  const _RatingStatCard({
    required this.label,
    required this.count,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 6),
          Text(
            '$count',
            style: AppTextStyles.headingLarge.copyWith(color: color),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 9,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

/// The conversion moment for a topic quiz: they've just seen the feature work,
/// so this is when "now do it on your actual syllabus" lands hardest.
class _UploadNudgeBanner extends StatelessWidget {
  const _UploadNudgeBanner();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(Icons.upload_file_rounded,
                  size: 20, color: AppColors.primary),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Quizzed from general knowledge',
                      style: AppTextStyles.labelMedium),
                  const SizedBox(height: 2),
                  Text(
                    'Upload your course notes to get questions from your own '
                    'syllabus.',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => context.push('/materials/add'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Upload'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExplainChip extends StatelessWidget {
  final VoidCallback onTap;

  const _ExplainChip({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Material(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lightbulb_rounded,
                    size: 14, color: AppColors.primary),
                const SizedBox(width: 7),
                Text(
                  'Explain this',
                  style: AppTextStyles.caption.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnswerRow extends StatelessWidget {
  final String label;
  final String text;
  final Color color;
  final IconData icon;

  const _AnswerRow({
    required this.label,
    required this.text,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 8),
          Text(
            '$label: ',
            style: AppTextStyles.bodySmall.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: AppTextStyles.bodySmall.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
