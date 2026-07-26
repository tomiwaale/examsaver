import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../models/competition_models.dart';
import '../providers/competition_provider.dart';

class CompetitionResultsScreen extends ConsumerWidget {
  final CompetitionModel competition;
  const CompetitionResultsScreen({super.key, required this.competition});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final attemptAsync = ref.watch(myAttemptProvider(competition.id));
    final leaderboardAsync = ref.watch(leaderboardProvider(competition.id));

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: attemptAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: AppColors.primary),
          ),
          error: (e, _) => _ErrorBody(
              message: friendlyError(e,
                  context: 'competition-attempt', action: 'load your results')),
          data: (attempt) => _ResultsBody(
            competition: competition,
            attempt: attempt,
            leaderboardAsync: leaderboardAsync,
          ),
        ),
      ),
    );
  }
}

// ── Main body ──────────────────────────────────────────────────────────────────

class _ResultsBody extends StatelessWidget {
  final CompetitionModel competition;
  final CompetitionAttempt? attempt;
  final AsyncValue<List<LeaderboardEntry>> leaderboardAsync;

  const _ResultsBody({
    required this.competition,
    required this.attempt,
    required this.leaderboardAsync,
  });

  @override
  Widget build(BuildContext context) {
    final totalQ = competition.questionCount;
    final score = attempt?.score ?? 0;
    final pct = totalQ > 0 ? score / totalQ : 0.0;

    return CustomScrollView(
      slivers: [
        // ── App bar ───────────────────────────────────────────────────────
        SliverAppBar(
          backgroundColor: AppColors.background,
          pinned: true,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.close_rounded,
                color: AppColors.textSecondary),
            onPressed: () => context.go('/competitions'),
          ),
          title: Text(competition.title,
              style: AppTextStyles.labelLarge,
              overflow: TextOverflow.ellipsis),
          centerTitle: true,
        ),

        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // ── Score card ─────────────────────────────────────────────
              _ScoreCard(score: score, total: totalQ, pct: pct),
              const SizedBox(height: 24),

              // ── Stats row ──────────────────────────────────────────────
              if (attempt != null)
                _StatsRow(attempt: attempt!, total: totalQ),
              const SizedBox(height: 28),

              // ── Leaderboard ────────────────────────────────────────────
              const Text('Leaderboard',
                  style: AppTextStyles.headingSmall),
              const SizedBox(height: 12),
              leaderboardAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child:
                        CircularProgressIndicator(color: AppColors.primary),
                  ),
                ),
                error: (e, _) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                      friendlyError(e,
                          context: 'competition-leaderboard',
                          action: 'load the leaderboard'),
                      style: AppTextStyles.bodySmall),
                ),
                data: (entries) => _LeaderboardList(
                  entries: entries,
                  myUserId: attempt?.userId,
                ),
              ),

              // ── Done button ────────────────────────────────────────────
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => context.go('/competitions'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('Back to Competitions'),
                ),
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

// ── Score card ────────────────────────────────────────────────────────────────

class _ScoreCard extends StatelessWidget {
  final int score;
  final int total;
  final double pct;

  const _ScoreCard({
    required this.score,
    required this.total,
    required this.pct,
  });

  (Color, String, IconData) get _tier {
    if (pct >= 0.8) return (AppColors.success, 'Excellent!', Icons.emoji_events_rounded);
    if (pct >= 0.6) return (AppColors.primary, 'Good job!', Icons.thumb_up_rounded);
    if (pct >= 0.4) return (AppColors.warning, 'Keep going!', Icons.trending_up_rounded);
    return (AppColors.error, 'Better luck next time', Icons.refresh_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final (color, message, icon) = _tier;
    final percent = (pct * 100).round();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.08),
            blurRadius: 20,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 32),
          ),
          const SizedBox(height: 16),
          Text(
            '$percent%',
            style: AppTextStyles.headingLarge.copyWith(
              fontSize: 48,
              color: color,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$score / $total correct',
            style: AppTextStyles.bodyMedium.copyWith(
                color: AppColors.textSecondary),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: AppTextStyles.labelLarge.copyWith(color: color),
          ),
          const SizedBox(height: 16),
          // Progress bar
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: pct,
              backgroundColor: AppColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation(color),
              minHeight: 8,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Stats row ─────────────────────────────────────────────────────────────────

class _StatsRow extends StatelessWidget {
  final CompetitionAttempt attempt;
  final int total;

  const _StatsRow({required this.attempt, required this.total});

  @override
  Widget build(BuildContext context) {
    final correct = attempt.answers.where((a) => a.isCorrect).length;
    final wrong = attempt.answers.where((a) => !a.isCorrect).length;
    final skipped = total - attempt.answers.length;

    return Row(
      children: [
        Expanded(
          child: _StatTile(
            label: 'Correct',
            value: '$correct',
            color: AppColors.success,
            icon: Icons.check_circle_outline_rounded,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _StatTile(
            label: 'Wrong',
            value: '$wrong',
            color: AppColors.error,
            icon: Icons.cancel_outlined,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _StatTile(
            label: 'Skipped',
            value: '$skipped',
            color: AppColors.textMuted,
            icon: Icons.remove_circle_outline_rounded,
          ),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;

  const _StatTile({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.15)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 6),
            Text(
              value,
              style: AppTextStyles.headingSmall
                  .copyWith(color: color, fontSize: 20),
            ),
            const SizedBox(height: 2),
            Text(label, style: AppTextStyles.caption),
          ],
        ),
      );
}

// ── Leaderboard ───────────────────────────────────────────────────────────────

class _LeaderboardList extends StatelessWidget {
  final List<LeaderboardEntry> entries;
  final String? myUserId;

  const _LeaderboardList({required this.entries, this.myUserId});

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Center(
          child: Text('No results yet',
              style: AppTextStyles.bodySmall),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: entries.length,
        separatorBuilder: (_, __) => const Divider(
          height: 1,
          indent: 16,
          endIndent: 16,
          color: AppColors.border,
        ),
        itemBuilder: (_, i) {
          final entry = entries[i];
          final isMe = entry.userId == myUserId;
          return _LeaderboardRow(entry: entry, isMe: isMe);
        },
      ),
    );
  }
}

class _LeaderboardRow extends StatelessWidget {
  final LeaderboardEntry entry;
  final bool isMe;

  const _LeaderboardRow({required this.entry, required this.isMe});

  Widget _rankBadge(int rank) {
    if (rank == 1) {
      return const Icon(Icons.emoji_events_rounded,
          color: Color(0xFFFFD700), size: 22);
    }
    if (rank == 2) {
      return const Icon(Icons.emoji_events_rounded,
          color: Color(0xFFB0BEC5), size: 22);
    }
    if (rank == 3) {
      return const Icon(Icons.emoji_events_rounded,
          color: Color(0xFFBF8A50), size: 22);
    }
    return SizedBox(
      width: 22,
      child: Text(
        '#${entry.rank}',
        style: AppTextStyles.caption.copyWith(
          fontWeight: FontWeight.w700,
          color: AppColors.textMuted,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: isMe
          ? AppColors.primary.withValues(alpha: 0.06)
          : Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          _rankBadge(entry.rank),
          const SizedBox(width: 12),
          // Avatar
          CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.surfaceVariant,
            backgroundImage: entry.avatarUrl != null
                ? NetworkImage(entry.avatarUrl!)
                : null,
            child: entry.avatarUrl == null
                ? Text(
                    (entry.displayName ?? '?').substring(0, 1).toUpperCase(),
                    style: AppTextStyles.labelMedium
                        .copyWith(color: AppColors.textSecondary),
                  )
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.displayName ?? 'Anonymous',
                  style: AppTextStyles.bodyMedium.copyWith(
                    fontWeight: isMe ? FontWeight.w700 : FontWeight.w500,
                    color: isMe ? AppColors.primary : AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (isMe)
                  Text('You',
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.primary)),
              ],
            ),
          ),
          // Score badge
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isMe
                  ? AppColors.primary.withValues(alpha: 0.12)
                  : AppColors.surfaceVariant,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${entry.score}',
              style: AppTextStyles.labelMedium.copyWith(
                color:
                    isMe ? AppColors.primary : AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Error body ────────────────────────────────────────────────────────────────

class _ErrorBody extends StatelessWidget {
  final String message;
  const _ErrorBody({required this.message});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: AppColors.error, size: 48),
              const SizedBox(height: 12),
              const Text('Could not load results',
                  style: AppTextStyles.labelLarge),
              const SizedBox(height: 6),
              Text(message,
                  style: AppTextStyles.bodySmall,
                  textAlign: TextAlign.center),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () => context.go('/competitions'),
                child: const Text('Back'),
              ),
            ],
          ),
        ),
      );
}
