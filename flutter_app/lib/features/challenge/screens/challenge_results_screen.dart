import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/quizify_button.dart';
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
                    QuizifyButton(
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
                    QuizifyButton(
                      label: 'Done',
                      variant: QuizifyButtonVariant.ghost,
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
          Text(
            'Question ${index + 1}',
            style: AppTextStyles.overline,
          ),
          const SizedBox(height: 8),
          Text(
            question.question,
            style: AppTextStyles.labelLarge.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 14),
          _AnswerSummaryRow(
            name: 'You',
            answer: myAnswer,
          ),
          const SizedBox(height: 8),
          _AnswerSummaryRow(
            name: opponentName,
            answer: opponentAnswer,
            sessionStillActive: sessionStillActive,
          ),
        ],
      ),
    );
  }
}

class _AnswerSummaryRow extends StatelessWidget {
  final String name;
  final ChallengeAnswer? answer;
  final bool sessionStillActive;

  const _AnswerSummaryRow({
    required this.name,
    required this.answer,
    this.sessionStillActive = false,
  });

  @override
  Widget build(BuildContext context) {
    final answered = answer != null;
    final correct = answered && answer!.isCorrect;
    final waiting = !answered && sessionStillActive;

    final color = waiting
        ? AppColors.textSecondary
        : !answered
            ? AppColors.textMuted
            : correct
                ? AppColors.success
                : AppColors.error;

    return Row(
      children: [
        Expanded(
          child: Text(
            name,
            style: AppTextStyles.bodyMedium,
          ),
        ),
        if (waiting)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Waiting…',
                style: AppTextStyles.labelLarge.copyWith(color: color),
              ),
            ],
          )
        else
          Text(
            !answered
                ? 'No answer'
                : correct
                    ? '+${answer!.points} pts'
                    : '0 pts',
            style: AppTextStyles.labelLarge.copyWith(color: color),
          ),
      ],
    );
  }
}
