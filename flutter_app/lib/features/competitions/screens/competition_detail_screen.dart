import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../models/competition_models.dart';
import '../providers/competition_provider.dart';

class CompetitionDetailScreen extends ConsumerStatefulWidget {
  final String competitionId;
  /// Set when the student arrived via an invite link or code. An invite-only
  /// competition isn't visible to them until they join, so the code is what
  /// lets this page load at all — and it is what `join_competition` checks.
  final String? inviteCode;

  const CompetitionDetailScreen({
    super.key,
    required this.competitionId,
    this.inviteCode,
  });

  @override
  ConsumerState<CompetitionDetailScreen> createState() =>
      _CompetitionDetailScreenState();
}

class _CompetitionDetailScreenState
    extends ConsumerState<CompetitionDetailScreen> {
  Timer? _ticker;
  bool _joining = false;
  String? _joinError;

  @override
  void initState() {
    super.initState();
    // Refresh countdown every second
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  CompetitionRef get _ref =>
      (id: widget.competitionId, inviteCode: widget.inviteCode);

  Future<void> _join(CompetitionModel comp) async {
    setState(() { _joining = true; _joinError = null; });
    try {
      await ref
          .read(activeAttemptProvider.notifier)
          .join(comp.id, inviteCode: widget.inviteCode);
      ref.invalidate(hasJoinedProvider(comp.id));
      ref.invalidate(competitionDetailProvider(_ref));
      ref.invalidate(competitionsListProvider(null));
    } catch (e) {
      // The seat cap, invite code and eligibility rules are all enforced in the
      // database, and they explain themselves — show what came back.
      setState(() => _joinError = friendlyError(e,
          context: 'competition-join', action: 'join this competition'));
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Auto-refresh when an admin changes the competition status remotely.
    ref.listen(competitionStatusChangesProvider, (_, __) {
      ref.invalidate(competitionDetailProvider(_ref));
      ref.invalidate(competitionsListProvider(null));
    });

    final compAsync = ref.watch(competitionDetailProvider(_ref));

    return compAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      ),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: Center(
            child: Text(friendlyError(e,
                context: 'competition-detail',
                action: 'load this competition'))),
      ),
      data: (comp) {
        if (comp == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Competition')),
            body: const Center(child: Text('Competition not found')),
          );
        }
        return _buildBody(comp);
      },
    );
  }

  Widget _buildBody(CompetitionModel comp) {
    final hasJoinedAsync = ref.watch(hasJoinedProvider(comp.id));
    final hasJoined = hasJoinedAsync.valueOrNull ?? false;
    final isWithinWindow = comp.isWithinWindow;
    final isEnded = comp.isEnded;
    final timeUntilStart = comp.timeUntilStart;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: CustomScrollView(
        slivers: [
          // ── App bar / banner ────────────────────────────────────────────
          SliverAppBar(
            expandedHeight: comp.bannerUrl != null ? 180 : 80,
            pinned: true,
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            flexibleSpace: FlexibleSpaceBar(
              title: Text(
                comp.title,
                style: AppTextStyles.labelLarge.copyWith(color: Colors.white),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              background: comp.bannerUrl != null
                  ? Image.network(comp.bannerUrl!, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        color: AppColors.primaryDark,
                      ))
                  : Container(color: AppColors.primaryDark),
            ),
          ),

          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Org + status row ──────────────────────────────────
                  Row(
                    children: [
                      if (comp.orgLogoUrl != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(comp.orgLogoUrl!,
                              width: 32, height: 32, fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox.shrink()),
                        ),
                      if (comp.orgLogoUrl != null) const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          comp.orgName ?? 'ExamSaver',
                          style: AppTextStyles.labelMedium,
                        ),
                      ),
                      _StatusBadge(comp.status),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // ── Description ───────────────────────────────────────
                  if (comp.description != null &&
                      comp.description!.isNotEmpty) ...[
                    Text(comp.description!,
                        style: AppTextStyles.bodyMedium),
                    const SizedBox(height: 20),
                  ],

                  // ── Info grid ─────────────────────────────────────────
                  _InfoGrid(comp: comp),
                  const SizedBox(height: 20),

                  // ── Countdown ─────────────────────────────────────────
                  if (timeUntilStart != null && !isEnded)
                    _CountdownCard(duration: timeUntilStart),

                  if (isWithinWindow && !isEnded)
                    _ActiveWindowBanner(endsAt: comp.endsAt),

                  if (isEnded)
                    _EndedBanner(comp: comp),

                  const SizedBox(height: 24),

                  // ── Join error ────────────────────────────────────────
                  if (_joinError != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(_joinError!,
                          style: AppTextStyles.bodySmall
                              .copyWith(color: AppColors.error)),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // ── Action button ─────────────────────────────────────
                  if (!isEnded)
                    _ActionButton(
                      comp: comp,
                      hasJoined: hasJoined,
                      joining: _joining,
                      isWithinWindow: isWithinWindow,
                      onJoin: () => _join(comp),
                      onEnter: () => context.push(
                        '/competitions/${comp.id}/live',
                        extra: comp,
                      ),
                    ),

                  if (isEnded) ...[
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => context.push(
                          '/competitions/${comp.id}/results',
                          extra: comp,
                        ),
                        icon: const Icon(Icons.leaderboard_rounded),
                        label: const Text('View Leaderboard'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.primary,
                          side: const BorderSide(color: AppColors.primary),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Info grid ─────────────────────────────────────────────────────────────────

class _InfoGrid extends StatelessWidget {
  final CompetitionModel comp;
  const _InfoGrid({required this.comp});

  @override
  Widget build(BuildContext context) {
    final rows = <(IconData, String, String)>[
      (Icons.timer_outlined, 'Duration', comp.durationLabel),
      (Icons.quiz_outlined, 'Questions', '${comp.questionCount}'),
      (Icons.people_outline_rounded, 'Participants', '${comp.participantCount}'),
      if (comp.maxParticipants != null)
        (Icons.group_add_outlined, 'Max seats', '${comp.maxParticipants}'),
      if (comp.startsAt != null)
        (Icons.play_circle_outline_rounded, 'Starts',
            _fmt(comp.startsAt!)),
      if (comp.endsAt != null)
        (Icons.stop_circle_outlined, 'Window closes', _fmt(comp.endsAt!)),
      (comp.randomizeQuestions
              ? Icons.shuffle_rounded
              : Icons.format_list_numbered_rounded,
          'Question order',
          comp.randomizeQuestions ? 'Randomised per student' : 'Fixed'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: rows.asMap().entries.map((entry) {
          final i = entry.key;
          final (icon, label, value) = entry.value;
          return Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Icon(icon, size: 18, color: AppColors.primary),
                    const SizedBox(width: 12),
                    Text(label, style: AppTextStyles.bodySmall),
                    const Spacer(),
                    Text(value,
                        style: AppTextStyles.labelLarge
                            .copyWith(fontSize: 13)),
                  ],
                ),
              ),
              if (i < rows.length - 1)
                const Divider(height: 1, indent: 46, color: AppColors.divider),
            ],
          );
        }).toList(),
      ),
    );
  }

  String _fmt(DateTime dt) {
    final local = dt.toLocal();
    return '${local.day} ${_month(local.month)} · '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  String _month(int m) => const [
        '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m];
}

// ── Countdown card ────────────────────────────────────────────────────────────

class _CountdownCard extends StatelessWidget {
  final Duration duration;
  const _CountdownCard({required this.duration});

  @override
  Widget build(BuildContext context) {
    final d = duration;
    final parts = [
      if (d.inDays > 0) ('${d.inDays}', 'DAYS'),
      (d.inHours.remainder(24).toString().padLeft(2, '0'), 'HRS'),
      (d.inMinutes.remainder(60).toString().padLeft(2, '0'), 'MIN'),
      (d.inSeconds.remainder(60).toString().padLeft(2, '0'), 'SEC'),
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text('STARTS IN',
              style: AppTextStyles.overline.copyWith(color: Colors.white70)),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: parts.asMap().entries.expand((entry) {
              final (val, unit) = entry.value;
              return [
                Column(
                  children: [
                    Text(val,
                        style: const TextStyle(
                            fontFamily: AppTextStyles.displayFont,
                            fontSize: 36,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -1)),
                    Text(unit,
                        style: AppTextStyles.overline
                            .copyWith(color: Colors.white70)),
                  ],
                ),
                if (entry.key < parts.length - 1)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 20, left: 8, right: 8),
                    child: Text(':',
                        style: TextStyle(
                            color: Colors.white70,
                            fontSize: 28,
                            fontWeight: FontWeight.w300)),
                  ),
              ];
            }).toList(),
          ),
        ],
      ),
    );
  }
}

// ── Active window banner ──────────────────────────────────────────────────────

class _ActiveWindowBanner extends StatelessWidget {
  final DateTime? endsAt;
  const _ActiveWindowBanner({required this.endsAt});

  @override
  Widget build(BuildContext context) {
    final remaining = endsAt?.difference(DateTime.now().toUtc());
    final label = (remaining != null && remaining.inMinutes < 60)
        ? 'Window closes in ${remaining.inMinutes}m'
        : 'Competition window is open';

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.1),
        border: Border.all(color: AppColors.success.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded,
              color: AppColors.success, size: 20),
          const SizedBox(width: 10),
          Text(label,
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.success,
                      fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

// ── Ended banner ──────────────────────────────────────────────────────────────

class _EndedBanner extends StatelessWidget {
  final CompetitionModel comp;
  const _EndedBanner({required this.comp});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.textMuted.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const Icon(Icons.flag_rounded,
                color: AppColors.textMuted, size: 20),
            const SizedBox(width: 10),
            Text('This competition has ended',
                style: AppTextStyles.bodyMedium
                    .copyWith(color: AppColors.textSecondary)),
          ],
        ),
      );
}

// ── Action button ─────────────────────────────────────────────────────────────

class _ActionButton extends StatelessWidget {
  final CompetitionModel comp;
  final bool hasJoined;
  final bool joining;
  final bool isWithinWindow;
  final VoidCallback onJoin;
  final VoidCallback onEnter;

  const _ActionButton({
    required this.comp,
    required this.hasJoined,
    required this.joining,
    required this.isWithinWindow,
    required this.onJoin,
    required this.onEnter,
  });

  @override
  Widget build(BuildContext context) {
    // Not joined yet
    if (!hasJoined) {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: joining ? null : onJoin,
          icon: joining
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.group_add_rounded),
          label: Text(joining ? 'Joining…' : 'Join Competition'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
            textStyle: AppTextStyles.buttonText,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
          ),
        ),
      );
    }

    // Joined but window not open
    if (!isWithinWindow) {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: null,
          icon: const Icon(Icons.lock_clock_rounded),
          label: const Text('Quiz not started yet'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.surfaceVariant,
            foregroundColor: AppColors.textMuted,
            padding: const EdgeInsets.symmetric(vertical: 16),
            textStyle: AppTextStyles.buttonText,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
          ),
        ),
      );
    }

    // Joined + window open → Enter
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: onEnter,
        icon: const Icon(Icons.play_arrow_rounded),
        label: const Text('Enter Quiz'),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.success,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 16),
          textStyle: AppTextStyles.buttonText,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
        ),
      ),
    );
  }
}

// ── Status badge ──────────────────────────────────────────────────────────────

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge(this.status);

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'live'      => ('● LIVE', AppColors.success),
      'published' => ('UPCOMING', AppColors.info),
      'ended'     => ('ENDED', AppColors.textMuted),
      _           => (status.toUpperCase(), AppColors.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label,
          style: AppTextStyles.overline.copyWith(color: color)),
    );
  }
}
