import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/quiz_room_models.dart';
import '../providers/room_provider.dart';

class RoomLiveScreen extends ConsumerStatefulWidget {
  final String code;

  const RoomLiveScreen({super.key, required this.code});

  @override
  ConsumerState<RoomLiveScreen> createState() => _RoomLiveScreenState();
}

class _RoomLiveScreenState extends ConsumerState<RoomLiveScreen> {
  Timer? _ticker;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(roomProvider.notifier).loadRoom(widget.code),
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
      _checkTimeUp();
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    ref.read(roomProvider.notifier).unsubscribe();
    super.dispose();
  }

  Future<void> _checkTimeUp() async {
    if (_finishing) return;
    final room = ref.read(roomProvider).room;
    if (room == null || !room.isOver) return;
    _finishing = true;
    await ref.read(roomProvider.notifier).completeRoom(widget.code);
    if (mounted) context.go('/room/results/${widget.code}');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<RoomState>(roomProvider, (_, next) {
      if (next.room?.status == 'completed' && mounted) {
        context.go('/room/results/${widget.code}');
      }
    });

    final state = ref.watch(roomProvider);
    final room = state.room;

    if (state.loading && room == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (room == null || room.startedAt == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (state.questions.isEmpty) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final now = DateTime.now();
    final elapsed = now.difference(room.startedAt!).inSeconds;
    final currentIndex =
        (elapsed ~/ room.timePerQuestion).clamp(0, room.questionCount - 1);
    final secondsIntoQuestion = elapsed % room.timePerQuestion;
    final secondsLeft = room.timePerQuestion - secondsIntoQuestion;

    if (currentIndex >= state.questions.length) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final question = state.questions[currentIndex];
    final myAnswer = state.myAnswers[currentIndex];
    final progress = secondsLeft / room.timePerQuestion;
    final players = state.sortedPlayers;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Header: question counter + timer
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Row(
                children: [
                  Text(
                    'Q${currentIndex + 1}/${room.questionCount}',
                    style: AppTextStyles.bodyMedium.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  _TimerBadge(secondsLeft: secondsLeft, progress: progress),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // Progress bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: LinearProgressIndicator(
                value: (currentIndex + 1) / room.questionCount,
                backgroundColor: AppColors.surfaceVariant,
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 20),

            // Question text
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  question.question,
                  style: AppTextStyles.bodyLarge.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Answer options
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: question.options.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _OptionTile(
                  label: question.options[i],
                  state: myAnswer == null
                      ? _OptionState.idle
                      : i == myAnswer.selectedIndex
                          ? (myAnswer.isCorrect
                              ? _OptionState.correct
                              : _OptionState.wrong)
                          : i == question.correctIndex && !myAnswer.isCorrect
                              ? _OptionState.reveal
                              : _OptionState.idle,
                  onTap: myAnswer != null
                      ? null
                      : () => _submit(question, i, secondsIntoQuestion * 1000),
                ),
              ),
            ),
            const SizedBox(height: 8),

            // Mini live leaderboard (top 3)
            if (players.isNotEmpty)
              _MiniLeaderboard(players: players.take(3).toList()),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Future<void> _submit(
    QuizRoomQuestion question,
    int selectedIndex,
    int timeTakenMs,
  ) async {
    await ref.read(roomProvider.notifier).submitAnswer(
          roomCode: widget.code,
          question: question,
          selectedIndex: selectedIndex,
          timeTakenMs: timeTakenMs,
        );
  }
}

// ── Timer badge ───────────────────────────────────────────────────────────────

class _TimerBadge extends StatelessWidget {
  final int secondsLeft;
  final double progress;

  const _TimerBadge({required this.secondsLeft, required this.progress});

  Color get _color {
    if (progress > 0.5) return AppColors.success;
    if (progress > 0.25) return AppColors.warning;
    return AppColors.error;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: _color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 14, color: _color),
          const SizedBox(width: 4),
          Text(
            '$secondsLeft s',
            style: AppTextStyles.bodySmall.copyWith(
              color: _color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Option tile ───────────────────────────────────────────────────────────────

enum _OptionState { idle, correct, wrong, reveal }

class _OptionTile extends StatelessWidget {
  final String label;
  final _OptionState state;
  final VoidCallback? onTap;

  const _OptionTile({
    required this.label,
    required this.state,
    required this.onTap,
  });

  Color get _bg {
    return switch (state) {
      _OptionState.correct => AppColors.success.withValues(alpha: 0.15),
      _OptionState.wrong   => AppColors.error.withValues(alpha: 0.12),
      _OptionState.reveal  => AppColors.success.withValues(alpha: 0.08),
      _OptionState.idle    => AppColors.surface,
    };
  }

  Color get _border {
    return switch (state) {
      _OptionState.correct => AppColors.success,
      _OptionState.wrong   => AppColors.error,
      _OptionState.reveal  => AppColors.success.withValues(alpha: 0.5),
      _OptionState.idle    => AppColors.textMuted.withValues(alpha: 0.3),
    };
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: _bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _border, width: 1.5),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: AppTextStyles.bodyMedium.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (state == _OptionState.correct)
              const Icon(Icons.check_circle_rounded,
                  color: AppColors.success, size: 20),
            if (state == _OptionState.wrong)
              const Icon(Icons.cancel_rounded,
                  color: AppColors.error, size: 20),
          ],
        ),
      ),
    );
  }
}

// ── Mini leaderboard ──────────────────────────────────────────────────────────

class _MiniLeaderboard extends StatelessWidget {
  final List<QuizRoomPlayer> players;

  const _MiniLeaderboard({required this.players});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (int i = 0; i < players.length; i++)
            _MiniPlayerChip(player: players[i], rank: i + 1),
        ],
      ),
    );
  }
}

class _MiniPlayerChip extends StatelessWidget {
  final QuizRoomPlayer player;
  final int rank;

  const _MiniPlayerChip({required this.player, required this.rank});

  @override
  Widget build(BuildContext context) {
    const medals = ['🥇', '🥈', '🥉'];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(medals[rank - 1], style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 2),
        Text(
          player.displayName.length > 8
              ? '${player.displayName.substring(0, 7)}…'
              : player.displayName,
          style: AppTextStyles.labelSmall,
        ),
        Text(
          '${player.score} pts',
          style: AppTextStyles.labelSmall.copyWith(
            color: AppColors.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
