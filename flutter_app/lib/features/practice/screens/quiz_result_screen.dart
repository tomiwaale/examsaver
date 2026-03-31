import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/quizify_button.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../social/widgets/share_bottom_sheet.dart';

// ── Data models ───────────────────────────────────────────────────────────────

class McqAnswerResult {
  final String question;
  final List<String> options;
  final int correctIndex;
  final int? userIndex;
  final String? explanation;

  const McqAnswerResult({
    required this.question,
    required this.options,
    required this.correctIndex,
    this.userIndex,
    this.explanation,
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

class QuizResultScreen extends ConsumerWidget {
  final _QuizType _type;
  final int score;
  final int total;
  final List<McqAnswerResult>? mcqResults;
  final FlashcardRatings? flashcardRatings;
  final ResultShareConfig? shareConfig;

  const QuizResultScreen.mcq({
    super.key,
    required this.score,
    required this.total,
    this.mcqResults,
    this.shareConfig,
  })  : _type = _QuizType.mcq,
        flashcardRatings = null;

  const QuizResultScreen.fillBlank({
    super.key,
    required this.score,
    required this.total,
    this.shareConfig,
  })  : _type = _QuizType.fillBlank,
        mcqResults = null,
        flashcardRatings = null;

  const QuizResultScreen.flashcard({
    super.key,
    required FlashcardRatings ratings,
    this.shareConfig,
  })  : _type = _QuizType.flashcard,
        score = 0,
        total = 0,
        mcqResults = null,
        flashcardRatings = ratings;

  double get _pct => total > 0 ? score / total : 0;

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
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _buildHeader(context)),
          if (_type != _QuizType.flashcard) ...[
            SliverToBoxAdapter(child: _buildStatsRow()),
            if (mcqResults != null) ...[
              SliverToBoxAdapter(child: _buildReviewHeader()),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (ctx, i) => _buildReviewItem(mcqResults![i], i),
                  childCount: mcqResults!.length,
                ),
              ),
            ],
          ] else
            SliverToBoxAdapter(child: _buildFlashcardStats()),
          SliverToBoxAdapter(child: _buildActions(context, ref)),
          const SliverToBoxAdapter(child: SizedBox(height: 40)),
        ],
      ),
    );
  }

  // ── Header ─────────────────────────────────────────────────────────────────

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
              // Close
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _title,
                style: AppTextStyles.headingLarge
                    .copyWith(color: Colors.white, fontSize: 26),
              ),
              const SizedBox(height: 36),
              if (_type != _QuizType.flashcard) ...[
                _ScoreCircle(
                  score: score,
                  total: total,
                  percentage: _pct,
                  gradeColor: _gradeColor,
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
                          color: _gradeColor,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _grade,
                          style: AppTextStyles.labelLarge.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        _message,
                        style: AppTextStyles.labelLarge
                            .copyWith(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.style_rounded,
                      size: 48, color: Colors.white),
                ),
                const SizedBox(height: 18),
                Text(
                  '${flashcardRatings!.total} cards reviewed',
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

  // ── Stats row (MCQ / fill-blank) ───────────────────────────────────────────

  Widget _buildStatsRow() {
    final wrong = total - score;
    final accuracy = total > 0 ? (score / total * 100).round() : 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
      child: Row(
        children: [
          _StatCard(
            value: '$score',
            label: 'Correct',
            color: AppColors.success,
            icon: Icons.check_circle_rounded,
          ),
          const SizedBox(width: 12),
          _StatCard(
            value: '$wrong',
            label: 'Wrong',
            color: AppColors.error,
            icon: Icons.cancel_rounded,
          ),
          const SizedBox(width: 12),
          _StatCard(
            value: '$accuracy%',
            label: 'Accuracy',
            color: AppColors.info,
            icon: Icons.bar_chart_rounded,
          ),
        ],
      ),
    );
  }

  // ── Flashcard rating stats ─────────────────────────────────────────────────

  Widget _buildFlashcardStats() {
    final r = flashcardRatings!;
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

  // ── Question review (MCQ) ──────────────────────────────────────────────────

  Widget _buildReviewHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 10),
      child: Row(
        children: [
          const Text('QUESTION REVIEW', style: AppTextStyles.overline),
          const Spacer(),
          Text('${mcqResults!.length} questions', style: AppTextStyles.caption),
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
          ],
        ),
      ),
    );
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  Widget _buildActions(BuildContext context, WidgetRef ref) {
    final config = shareConfig;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 0),
      child: Column(
        children: [
          if (config != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.bookmark_added_rounded,
                      color: AppColors.success, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'This result is already saved to your material, so you can reopen it, share it, or challenge a friend later.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: QuizifyButton(
                    label: 'Share',
                    variant: QuizifyButtonVariant.outline,
                    icon: Icons.share_rounded,
                    onTap: () => _openShareSheet(context, ref, 'share'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: QuizifyButton(
                    label: 'Challenge',
                    icon: Icons.emoji_events_rounded,
                    onTap: () => _openShareSheet(context, ref, 'challenge'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          QuizifyButton(
            label: 'Done',
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Future<void> _openShareSheet(
    BuildContext context,
    WidgetRef ref,
    String shareKind,
  ) async {
    final config = shareConfig;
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
      initialShareKind: shareKind,
    );
  }

  Future<String?> _resolveStudySetId(ResultShareConfig config) async {
    if (config.materialId.isEmpty) return null;
    final row = await Supabase.instance.client
        .from('study_sets')
        .select('id')
        .eq('material_id', config.materialId)
        .eq('type', config.setType)
        .maybeSingle();
    return row == null ? null : row['id'] as String;
  }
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
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: 136,
            height: 136,
            child: CircularProgressIndicator(
              value: percentage,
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
                      text: '$score',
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
                '${(percentage * 100).round()}%',
                style: AppTextStyles.bodySmall
                    .copyWith(color: Colors.white60, fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  final IconData icon;

  const _StatCard({
    required this.value,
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
            Text(
              value,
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
