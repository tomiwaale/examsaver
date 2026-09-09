import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/animated_count.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/skeleton.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../streak/providers/freeze_provider.dart';
import '../providers/analytics_provider.dart';

class AnalyticsScreen extends ConsumerWidget {
  const AnalyticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dataAsync = ref.watch(analyticsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: const Text('Statistics', style: AppTextStyles.headingSmall),
      ),
      body: dataAsync.when(
        loading: () => const _AnalyticsSkeleton(),
        error: (e, _) => Center(
          child: Text(
              friendlyError(e, context: 'analytics', action: 'load your stats'),
              style: AppTextStyles.bodyMedium),
        ),
        data: (data) => _AnalyticsBody(data: data),
      ),
    );
  }
}

class _AnalyticsBody extends ConsumerWidget {
  final AnalyticsData data;
  const _AnalyticsBody({required this.data});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // Top stats row
              Row(
                children: [
                  _StatTile(
                    value: data.totalCardsReviewed,
                    label: 'Cards Reviewed',
                    icon: Icons.style_rounded,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 12),
                  _StatTile(
                    value: data.currentStreak,
                    label: 'Day Streak',
                    icon: Icons.local_fire_department_rounded,
                    color: AppColors.streakFire,
                  ),
                  const SizedBox(width: 12),
                  _StatTile(
                    value: data.accuracy * 100,
                    format: (v) => '${v.round()}%',
                    label: 'Accuracy',
                    icon: Icons.track_changes_rounded,
                    color: AppColors.success,
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Activity chart
              _SectionHeader(
                title: 'Last 7 Days',
                subtitle:
                    '${data.last7DaysCounts.reduce((a, b) => a + b)} reviews total',
              ),
              const SizedBox(height: 12),
              _ActivityChart(counts: data.last7DaysCounts),
              const SizedBox(height: 24),

              // Rating breakdown
              const _SectionHeader(
                title: 'Rating Breakdown',
                subtitle: 'How well you know your cards',
              ),
              const SizedBox(height: 12),
              _RatingBreakdown(
                ratingCounts: data.ratingCounts,
                total: data.totalCardsReviewed,
              ),
              const SizedBox(height: 24),

              // XP & materials
              Row(
                children: [
                  _StatTile(
                    value: data.totalXp,
                    format: (v) => _formatXp(v.round()),
                    label: 'Total XP',
                    icon: Icons.emoji_events_rounded,
                    color: AppColors.gold,
                  ),
                  const SizedBox(width: 12),
                  _StatTile(
                    value: data.totalMaterials,
                    label: 'Materials',
                    icon: Icons.menu_book_rounded,
                    color: AppColors.info,
                  ),
                  const SizedBox(width: 12),
                  _StatTile(
                    value: data.uploadsUsedThisMonth,
                    label: 'Uploads / mo',
                    icon: Icons.upload_rounded,
                    color: AppColors.accent,
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Streak freeze section
              _StreakFreezeCard(ref: ref),
              const SizedBox(height: 60),
            ]),
          ),
        ),
      ],
    );
  }

  String _formatXp(int xp) {
    if (xp >= 1000) {
      final k = xp / 1000;
      return k == k.roundToDouble()
          ? '${k.toInt()}K'
          : '${k.toStringAsFixed(1)}K';
    }
    return '$xp';
  }
}

// ── Loading skeleton ──────────────────────────────────────────────────────────

class _AnalyticsSkeleton extends StatelessWidget {
  const _AnalyticsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Skeleton.shimmer(
      child: const Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SkeletonTileRow(),
            SizedBox(height: 20),
            SkeletonBox(height: 180, radius: 18),
            SizedBox(height: 24),
            SkeletonBox(height: 150, radius: 18),
            SizedBox(height: 24),
            _SkeletonTileRow(),
          ],
        ),
      ),
    );
  }
}

class _SkeletonTileRow extends StatelessWidget {
  const _SkeletonTileRow();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Expanded(child: SkeletonBox(height: 92, radius: 16)),
        SizedBox(width: 12),
        Expanded(child: SkeletonBox(height: 92, radius: 16)),
        SizedBox(width: 12),
        Expanded(child: SkeletonBox(height: 92, radius: 16)),
      ],
    );
  }
}

// ── Section header ────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  const _SectionHeader({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title, style: AppTextStyles.headingSmall),
        Text(subtitle,
            style: AppTextStyles.caption.copyWith(color: AppColors.textMuted)),
      ],
    );
  }
}

// ── Stat tile ─────────────────────────────────────────────────────────────────

class _StatTile extends StatelessWidget {
  final num value;
  final String label;
  final IconData icon;
  final Color color;

  /// Renders the in-flight value. Defaults to a plain rounded integer; tiles
  /// showing a unit or an abbreviation pass their own so the suffix rides along
  /// with the count instead of appearing only at the end.
  final String Function(num)? format;

  const _StatTile({
    required this.value,
    this.format,
    required this.label,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 6),
            AnimatedCount(
              value: value,
              format: format ?? (v) => '${v.round()}',
              style: AppTextStyles.headingSmall.copyWith(color: color),
            ),
            const SizedBox(height: 2),
            Text(label,
                style: AppTextStyles.caption, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

// ── Activity bar chart ────────────────────────────────────────────────────────

class _ActivityChart extends StatelessWidget {
  final List<int> counts;
  const _ActivityChart({required this.counts});

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final maxVal = counts.reduce((a, b) => a > b ? a : b).toDouble();
    final today = DateTime.now().weekday - 1; // 0=Mon

    return Container(
      height: 180,
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: BarChart(
        BarChartData(
          maxY: (maxVal == 0 ? 5 : maxVal * 1.25),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipItem: (group, _, rod, __) => BarTooltipItem(
                '${rod.toY.round()} reviews',
                AppTextStyles.caption,
              ),
            ),
          ),
          titlesData: FlTitlesData(
            show: true,
            leftTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, _) => Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _days[value.toInt()],
                    style: AppTextStyles.caption.copyWith(
                      color: value.toInt() == today
                          ? AppColors.primary
                          : AppColors.textMuted,
                      fontWeight: value.toInt() == today
                          ? FontWeight.w700
                          : FontWeight.normal,
                    ),
                  ),
                ),
              ),
            ),
          ),
          gridData: FlGridData(
            drawHorizontalLine: true,
            getDrawingHorizontalLine: (_) => const FlLine(
              color: AppColors.divider,
              strokeWidth: 1,
            ),
            drawVerticalLine: false,
          ),
          borderData: FlBorderData(show: false),
          barGroups: List.generate(
            7,
            (i) => BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: counts[i].toDouble(),
                  color: i == today
                      ? AppColors.primary
                      : AppColors.primary.withValues(alpha: 0.35),
                  width: 20,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(6)),
                  backDrawRodData: BackgroundBarChartRodData(
                    show: true,
                    toY: maxVal == 0 ? 5 : maxVal * 1.25,
                    color: AppColors.surfaceVariant,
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

// ── Rating breakdown ──────────────────────────────────────────────────────────

class _RatingBreakdown extends StatelessWidget {
  final Map<String, int> ratingCounts;
  final int total;

  const _RatingBreakdown({
    required this.ratingCounts,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final items = [
      ('Again', 'again', AppColors.again, Icons.refresh_rounded),
      ('Hard', 'hard', AppColors.hard, Icons.sentiment_neutral_rounded),
      ('Good', 'good', AppColors.good, Icons.sentiment_satisfied_rounded),
      ('Easy', 'easy', AppColors.easy, Icons.sentiment_very_satisfied_rounded),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          for (final (label, key, color, icon) in items) ...[
            _RatingRow(
              label: label,
              icon: icon,
              color: color,
              count: ratingCounts[key] ?? 0,
              total: total,
            ),
            if (key != 'easy') const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _RatingRow extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final int count;
  final int total;

  const _RatingRow({
    required this.label,
    required this.icon,
    required this.color,
    required this.count,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final pct = total > 0 ? count / total : 0.0;

    return Row(
      children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 10),
        SizedBox(
          width: 44,
          child: Text(label,
              style: AppTextStyles.bodySmall
                  .copyWith(fontWeight: FontWeight.w600)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 8,
              backgroundColor: AppColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 28,
          child: Text(
            '$count',
            style: AppTextStyles.labelSmall.copyWith(color: color),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}

// ── Streak freeze card ────────────────────────────────────────────────────────

class _StreakFreezeCard extends ConsumerWidget {
  final WidgetRef ref;
  const _StreakFreezeCard({required this.ref});

  @override
  Widget build(BuildContext context, WidgetRef widgetRef) {
    final sub = widgetRef.watch(subscriptionProvider);
    final freezeAsync = widgetRef.watch(streakFreezeProvider);
    final maxFreezes = sub.limits.streakFreezesPerMonth;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.info.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.ac_unit_rounded,
                    color: AppColors.info, size: 20),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Streak Freeze', style: AppTextStyles.labelLarge),
                  Text(
                    maxFreezes == 0
                        ? 'Not available on Free plan'
                        : maxFreezes == -1
                            ? 'Unlimited (Premium)'
                            : '$maxFreezes available per month',
                    style: AppTextStyles.caption
                        .copyWith(color: AppColors.textMuted),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          freezeAsync.when(
            loading: () => const SizedBox(
              height: 32,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (_, __) => const SizedBox.shrink(),
            data: (state) {
              if (state.isFrozenToday) {
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.info.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.check_circle_rounded,
                          color: AppColors.info, size: 18),
                      SizedBox(width: 8),
                      Text('Streak is frozen today — you\'re safe!',
                          style: AppTextStyles.bodySmall),
                    ],
                  ),
                );
              }

              return SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final allowed = await UpgradeGuard.checkStreakFreeze(
                        context, widgetRef);
                    if (!allowed || !context.mounted) return;
                    await _applyFreeze(context, widgetRef);
                  },
                  icon: const Icon(Icons.ac_unit_rounded, size: 18),
                  label: Text(
                    maxFreezes == 0
                        ? 'Upgrade to Use Streak Freeze'
                        : 'Freeze My Streak Today',
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.info,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    textStyle: AppTextStyles.buttonText,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _applyFreeze(BuildContext context, WidgetRef ref) async {
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;

      // Single source of truth: the RPC picks the day at risk, writes
      // streak_frozen_until, and fires the haptic + notification. Writing the
      // profile from here as well used to stamp the wrong day and silently
      // defeat the freeze.
      final result = await activateFreeze(ref);

      // Refresh freeze state
      ref.invalidate(streakFreezeProvider);

      if (context.mounted) {
        final restored = result.restoredStreak;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              restored != null
                  ? 'Your $restored-day streak is back — the missed day is covered.'
                  : result.protectsToday
                      ? 'Streak frozen for today! Your streak is safe.'
                      : 'Freeze active for tomorrow — your streak survives if you miss it.',
            ),
            backgroundColor: AppColors.info,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on StreakNotProtectableException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString()),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e,
                context: 'apply-freeze', action: 'apply your freeze')),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }
}
