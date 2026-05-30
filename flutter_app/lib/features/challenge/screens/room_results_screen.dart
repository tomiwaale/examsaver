import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../models/quiz_room_models.dart';
import '../providers/room_provider.dart';

class RoomResultsScreen extends ConsumerStatefulWidget {
  final String code;

  const RoomResultsScreen({super.key, required this.code});

  @override
  ConsumerState<RoomResultsScreen> createState() => _RoomResultsScreenState();
}

class _RoomResultsScreenState extends ConsumerState<RoomResultsScreen> {
  String get _myUserId =>
      Supabase.instance.client.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(roomProvider.notifier).loadRoom(widget.code),
    );
  }

  @override
  void dispose() {
    ref.read(roomProvider.notifier).unsubscribe();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(roomProvider);
    final room = state.room;

    if (state.loading && room == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (room == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Results')),
        body: Center(
          child: Text(state.error ?? 'Room not found',
              style: AppTextStyles.bodyMedium),
        ),
      );
    }

    final players = state.sortedPlayers;
    final myPlayer = players.firstWhere(
      (p) => p.userId == _myUserId,
      orElse: () => players.isNotEmpty ? players.first : QuizRoomPlayer(
        id: '',
        roomId: room.id,
        displayName: 'You',
        score: 0,
        finished: true,
        joinedAt: DateTime.now(),
      ),
    );

    final myRank = players.indexOf(myPlayer) + 1;
    final totalQuestions = room.questionCount;
    final myAnswers = state.myAnswers;
    final correctCount =
        myAnswers.values.where((a) => a.isCorrect).length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        automaticallyImplyLeading: false,
        title: Text(
          'Final Results',
          style: AppTextStyles.headingMedium,
        ),
        centerTitle: true,
      ),
      body: Column(
        children: [
          // My result card
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: _MyResultCard(
              rank: myRank,
              total: players.length,
              score: myPlayer.score,
              correct: correctCount,
              totalQuestions: totalQuestions,
            ),
          ),

          // Full leaderboard
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Row(
              children: [
                Text(
                  'Leaderboard',
                  style: AppTextStyles.bodyMedium
                      .copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                Text(
                  '${players.length} players',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              itemCount: players.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) => _LeaderboardRow(
                rank: i + 1,
                player: players[i],
                isMe: players[i].userId == _myUserId,
                totalQuestions: totalQuestions,
              ),
            ),
          ),

          // Done button
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
            child: ExamSaverButton(
              label: 'Done',
              onTap: () => context.go('/home'),
            ),
          ),
        ],
      ),
    );
  }
}

// ── My result summary card ────────────────────────────────────────────────────

class _MyResultCard extends StatelessWidget {
  final int rank;
  final int total;
  final int score;
  final int correct;
  final int totalQuestions;

  const _MyResultCard({
    required this.rank,
    required this.total,
    required this.score,
    required this.correct,
    required this.totalQuestions,
  });

  String get _rankEmoji {
    return switch (rank) {
      1 => '🥇',
      2 => '🥈',
      3 => '🥉',
      _ => '#$rank',
    };
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Text(
            _rankEmoji,
            style: const TextStyle(fontSize: 48),
          ),
          const SizedBox(height: 4),
          Text(
            rank == 1 ? 'You won!' : 'You placed #$rank of $total',
            style: AppTextStyles.headingMedium.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _StatChip(label: 'Score', value: '$score pts'),
              _StatChip(
                label: 'Correct',
                value: '$correct/$totalQuestions',
              ),
              _StatChip(
                label: 'Accuracy',
                value: totalQuestions > 0
                    ? '${((correct / totalQuestions) * 100).round()}%'
                    : '–',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;

  const _StatChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: AppTextStyles.headingSmall.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label,
          style: AppTextStyles.bodySmall.copyWith(
            color: Colors.white70,
          ),
        ),
      ],
    );
  }
}

// ── Leaderboard row ───────────────────────────────────────────────────────────

class _LeaderboardRow extends StatelessWidget {
  final int rank;
  final QuizRoomPlayer player;
  final bool isMe;
  final int totalQuestions;

  const _LeaderboardRow({
    required this.rank,
    required this.player,
    required this.isMe,
    required this.totalQuestions,
  });

  @override
  Widget build(BuildContext context) {
    final medalEmoji = switch (rank) {
      1 => '🥇',
      2 => '🥈',
      3 => '🥉',
      _ => null,
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isMe
            ? AppColors.primary.withValues(alpha: 0.08)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: isMe
            ? Border.all(color: AppColors.primary.withValues(alpha: 0.3))
            : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: medalEmoji != null
                ? Text(medalEmoji,
                    style: const TextStyle(fontSize: 20),
                    textAlign: TextAlign.center)
                : Text(
                    '#$rank',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
          ),
          const SizedBox(width: 12),
          CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.primary.withValues(alpha: 0.12),
            backgroundImage: player.avatarUrl != null
                ? NetworkImage(player.avatarUrl!)
                : null,
            child: player.avatarUrl == null
                ? Text(
                    player.displayName.isNotEmpty
                        ? player.displayName[0].toUpperCase()
                        : '?',
                    style: AppTextStyles.labelSmall.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      player.displayName,
                      style: AppTextStyles.bodyMedium.copyWith(
                        fontWeight:
                            isMe ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    if (isMe) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'You',
                          style: AppTextStyles.labelSmall.copyWith(
                            color: Colors.white,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                    if (player.isGuest) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.warning.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'Guest',
                          style: AppTextStyles.labelSmall.copyWith(
                            color: AppColors.warning,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Text(
            '${player.score} pts',
            style: AppTextStyles.bodyMedium.copyWith(
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }
}
