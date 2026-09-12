import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../achievements/models/badge_model.dart';
import '../../achievements/providers/achievements_provider.dart';
import '../models/challenge_models.dart';
import '../providers/challenge_provider.dart';

class ChallengeResultsScreen extends ConsumerStatefulWidget {
  final String sessionId;

  const ChallengeResultsScreen({
    super.key,
    required this.sessionId,
  });

  @override
  ConsumerState<ChallengeResultsScreen> createState() =>
      _ChallengeResultsScreenState();
}

class _ChallengeResultsScreenState
    extends ConsumerState<ChallengeResultsScreen> {
  bool _badgeChecked = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      await ref
          .read(challengeProvider.notifier)
          .loadLiveSession(widget.sessionId);
      await ref
          .read(challengeProvider.notifier)
          .completeSessionIfFinished(widget.sessionId);
      // The match is over, so it must drop off the "continue where you left
      // off" lists rather than linger as something to rejoin.
      if (mounted) ref.invalidate(activeChallengesProvider);
    });
  }

  @override
  void dispose() {
    ref.read(challengeProvider.notifier).unsubscribe();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(challengeProvider);
    final session = state.session;

    // Award first-win badge exactly once, after result is known
    if (!_badgeChecked && session != null && !state.loading) {
      final didWin = state.myScore.compareTo(state.opponentScore) > 0;
      if (didWin) {
        _badgeChecked = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          awardBadgeIfNew(
            BadgeId.firstChallengeWin,
            context: context,
            ref: ref,
          );
        });
      } else {
        _badgeChecked = true;
      }
    }

    if (state.loading && session == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (session == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Results')),
        body: Center(
          child: Text(
            state.error ?? 'Could not load challenge results.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    final me = Supabase.instance.client.auth.currentUser?.id;
    final opponentName = me == session.challengerId
        ? (session.opponentName ?? 'Opponent')
        : (session.challengerName ?? 'Opponent');
    final myCorrect =
        state.myAnswers.values.where((answer) => answer.isCorrect).length;
    final opponentCorrect =
        state.opponentAnswers.values.where((answer) => answer.isCorrect).length;

    final (headline, accent) =
        switch (state.myScore.compareTo(state.opponentScore)) {
      > 0 => ('You won', AppColors.success),
      < 0 => ('$opponentName won', AppColors.error),
      _ => ('It\'s a tie', AppColors.warning),
    };

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        onPressed: () => context.go('/social'),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              accent == AppColors.success
                                  ? Icons.emoji_events_rounded
                                  : accent == AppColors.warning
                                      ? Icons.handshake_rounded
                                      : Icons.sports_score_rounded,
                              color: accent,
                              size: 38,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(headline, style: AppTextStyles.displayMedium),
                          const SizedBox(height: 8),
                          Text(
                            session.displayTopic,
                            textAlign: TextAlign.center,
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Row(
                            children: [
                              Expanded(
                                child: _ResultScoreCard(
                                  label: 'You',
                                  score: state.myScore,
                                  correct: myCorrect,
                                  total: state.questions.length,
                                  accent: AppColors.primary,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _ResultScoreCard(
                                  label: opponentName,
                                  score: state.opponentScore,
                                  correct: opponentCorrect,
                                  total: state.questions.length,
                                  accent: AppColors.accent,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _QuickStat(
                            label: 'Questions',
                            value: '${state.questions.length}',
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _QuickStat(
                            label: 'Timer',
                            value: '${session.timePerQuestion}s',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    ExamSaverButton(
                      label: 'Rematch',
                      icon: Icons.replay_rounded,
                      onTap: () {
                        final opponentId = me == session.challengerId
                            ? session.opponentId
                            : session.challengerId;
                        final opponentNameEncoded = Uri.encodeComponent(
                          opponentName,
                        );
                        context.go(
                          '/challenge/setup?opponentId=$opponentId&opponentName=$opponentNameEncoded',
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    ExamSaverButton(
                      label: 'Done',
                      variant: ExamSaverButtonVariant.ghost,
                      onTap: () => context.go('/social'),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: Column(
                  children: [
                    for (var index = 0;
                        index < state.questions.length;
                        index++) ...[
                      _QuestionResultTile(
                        index: index,
                        question: state.questions[index],
                        opponentName: opponentName,
                        myAnswer: state.myAnswers[state.questions[index].id],
                        opponentAnswer:
                            state.opponentAnswers[state.questions[index].id],
                        sessionStillActive: session.status == 'active',
                      ),
                      if (index != state.questions.length - 1)
                        const SizedBox(height: 12),
                    ],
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

class _ResultScoreCard extends StatelessWidget {
  final String label;
  final int score;
  final int correct;
  final int total;
  final Color accent;

  const _ResultScoreCard({
    required this.label,
    required this.score,
    required this.correct,
    required this.total,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Text(label, style: AppTextStyles.labelLarge),
          const SizedBox(height: 8),
          Text(
            '$score',
            style: AppTextStyles.displayMedium.copyWith(color: accent),
          ),
          const Text(
            'points',
            style: AppTextStyles.bodySmall,
          ),
          const SizedBox(height: 8),
          Text(
            '$correct / $total correct',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _QuickStat extends StatelessWidget {
  final String label;
  final String value;

  const _QuickStat({
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTextStyles.bodySmall),
          const SizedBox(height: 4),
          Text(value, style: AppTextStyles.headingSmall),
        ],
      ),
    );
  }
}

class _QuestionResultTile extends StatelessWidget {
  final int index;
  final ChallengeQuestion question;
  final String opponentName;
  final ChallengeAnswer? myAnswer;
  final ChallengeAnswer? opponentAnswer;
  final bool sessionStillActive;

  const _QuestionResultTile({
    required this.index,
    required this.question,
    required this.opponentName,
    required this.myAnswer,
    required this.opponentAnswer,
    required this.sessionStillActive,
  });

  @override
  Widget build(BuildContext context) {
    final mySelected = myAnswer?.selectedIndex;
    final opponentSelected = opponentAnswer?.selectedIndex;
    final correct = question.correctIndex;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Question ${index + 1}', style: AppTextStyles.overline),
              const Spacer(),
              if (myAnswer != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: myAnswer!.isCorrect
                        ? AppColors.success.withValues(alpha: 0.12)
                        : AppColors.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    myAnswer!.isCorrect ? '+${myAnswer!.points} pts' : '0 pts',
                    style: AppTextStyles.labelLarge.copyWith(
                      fontSize: 12,
                      color: myAnswer!.isCorrect
                          ? AppColors.success
                          : AppColors.error,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            question.question,
            style: AppTextStyles.labelLarge.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 14),
          ...List.generate(question.options.length, (i) {
            final isCorrect = i == correct;
            final iMyPick = i == mySelected;
            final isOpponentPick = i == opponentSelected;

            final Color bg;
            final Color border;
            final Color textColor;

            if (isCorrect) {
              bg = AppColors.success.withValues(alpha: 0.10);
              border = AppColors.success.withValues(alpha: 0.45);
              textColor = AppColors.success;
            } else if (iMyPick && !isCorrect) {
              bg = AppColors.error.withValues(alpha: 0.08);
              border = AppColors.error.withValues(alpha: 0.40);
              textColor = AppColors.error;
            } else {
              bg = Colors.transparent;
              border = AppColors.border;
              textColor = AppColors.textSecondary;
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        question.options[i],
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: isCorrect || (iMyPick && !isCorrect)
                              ? textColor
                              : AppColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (iMyPick)
                          Tooltip(
                            message: 'Your answer',
                            child: Icon(
                              isCorrect
                                  ? Icons.check_circle_rounded
                                  : Icons.cancel_rounded,
                              size: 16,
                              color: textColor,
                            ),
                          ),
                        if (iMyPick && isOpponentPick) const SizedBox(width: 4),
                        if (isOpponentPick)
                          Tooltip(
                            message: '$opponentName\'s answer',
                            child: Icon(
                              isCorrect
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.highlight_off_rounded,
                              size: 16,
                              color: isCorrect
                                  ? AppColors.success
                                  : AppColors.error,
                            ),
                          ),
                        if (isCorrect && mySelected == null && !isOpponentPick)
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 16,
                            color: AppColors.success,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
          // Opponent row (when they haven't answered yet or skipped)
          if (opponentAnswer == null)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 4),
              child: Row(
                children: [
                  const Icon(Icons.person_outline_rounded,
                      size: 14, color: AppColors.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                    sessionStillActive
                        ? '$opponentName is still answering…'
                        : '$opponentName didn\'t answer',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          if (question.explanation != null && question.explanation!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.lightbulb_outline_rounded,
                        size: 15, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        question.explanation!,
                        style: AppTextStyles.bodySmall.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
