import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../models/competition_models.dart';
import '../providers/competition_provider.dart';

class CompetitionsScreen extends ConsumerStatefulWidget {
  const CompetitionsScreen({super.key});

  @override
  ConsumerState<CompetitionsScreen> createState() => _CompetitionsScreenState();
}

class _CompetitionsScreenState extends ConsumerState<CompetitionsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _codeController = TextEditingController();
  bool _showCodeEntry = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.invalidate(competitionsListProvider(null));
    await ref
        .read(competitionsListProvider(null).future)
        .catchError((_) => <CompetitionModel>[]);
  }

  @override
  Widget build(BuildContext context) {
    // Invalidate the list whenever a competition's status changes remotely.
    ref.listen(competitionStatusChangesProvider, (_, __) {
      ref.invalidate(competitionsListProvider(null));
    });

    final allAsync = ref.watch(competitionsListProvider(null));

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // ── Header ───────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Row(
                children: [
                  const Text('Competitions',
                      style: AppTextStyles.headingMedium),
                  const Spacer(),
                  IconButton(
                    icon: Icon(
                      _showCodeEntry ? Icons.close_rounded : Icons.tag_rounded,
                      color: AppColors.primary,
                    ),
                    tooltip: 'Enter invite code',
                    onPressed: () =>
                        setState(() => _showCodeEntry = !_showCodeEntry),
                  ),
                ],
              ),
            ),

            // ── Invite-code entry ─────────────────────────────────────────
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              child: _showCodeEntry
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: _CodeEntryBar(
                        controller: _codeController,
                        onSubmit: (code) {
                          setState(() => _showCodeEntry = false);
                          context.push('/competitions/code/$code');
                        },
                      ),
                    )
                  : const SizedBox.shrink(),
            ),

            // ── Tabs ──────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: TabBar(
                  controller: _tabs,
                  indicator: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  indicatorSize: TabBarIndicatorSize.tab,
                  labelColor: Colors.white,
                  unselectedLabelColor: AppColors.textSecondary,
                  labelStyle: AppTextStyles.labelMedium
                      .copyWith(fontWeight: FontWeight.w700),
                  dividerColor: Colors.transparent,
                  tabs: const [
                    Tab(text: 'Live'),
                    Tab(text: 'Upcoming'),
                    Tab(text: 'Past'),
                  ],
                ),
              ),
            ),

            // ── Tab content ───────────────────────────────────────────────
            Expanded(
              child: allAsync.when(
                loading: () => const Center(
                  child: CircularProgressIndicator(color: AppColors.primary),
                ),
                error: (e, _) => _ErrorRetry(
                  message: e.toString(),
                  onRetry: () =>
                      ref.invalidate(competitionsListProvider(null)),
                ),
                data: (all) {
                  final now = DateTime.now().toUtc();
                  final live = all
                      .where((c) => c.status == 'live')
                      .toList();
                  final upcoming = all
                      .where((c) =>
                          c.isActive &&
                          (c.startsAt == null ||
                              c.startsAt!.isAfter(now)))
                      .toList();
                  final past = all
                      .where((c) => c.isEnded)
                      .toList();

                  return TabBarView(
                    controller: _tabs,
                    children: [
                      _CompetitionList(
                        items: live,
                        emptyTitle: 'No live competitions',
                        emptySubtitle:
                            'Check back when a competition goes live.',
                        emptyIcon: Icons.live_tv_rounded,
                        onRefresh: _refresh,
                      ),
                      _CompetitionList(
                        items: upcoming,
                        emptyTitle: 'Nothing scheduled yet',
                        emptySubtitle:
                            'Upcoming competitions will appear here.',
                        emptyIcon: Icons.event_rounded,
                        onRefresh: _refresh,
                      ),
                      _CompetitionList(
                        items: past,
                        emptyTitle: 'No past competitions',
                        emptySubtitle: 'Finished events will appear here.',
                        emptyIcon: Icons.history_rounded,
                        onRefresh: _refresh,
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Competition list ──────────────────────────────────────────────────────────

class _CompetitionList extends StatelessWidget {
  final List<CompetitionModel> items;
  final String emptyTitle;
  final String emptySubtitle;
  final IconData emptyIcon;
  final Future<void> Function() onRefresh;

  const _CompetitionList({
    required this.items,
    required this.emptyTitle,
    required this.emptySubtitle,
    required this.emptyIcon,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        color: AppColors.primary,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: 360,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceVariant,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(emptyIcon,
                          color: AppColors.textMuted, size: 32),
                    ),
                    const SizedBox(height: 16),
                    Text(emptyTitle,
                        style: AppTextStyles.headingSmall
                            .copyWith(fontSize: 16)),
                    const SizedBox(height: 6),
                    Text(emptySubtitle,
                        style: AppTextStyles.bodySmall,
                        textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: onRefresh,
      color: AppColors.primary,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (_, i) => _CompetitionCard(competition: items[i]),
      ),
    );
  }
}

// ── Competition card ──────────────────────────────────────────────────────────

class _CompetitionCard extends StatelessWidget {
  final CompetitionModel competition;
  const _CompetitionCard({required this.competition});

  @override
  Widget build(BuildContext context) {
    final c = competition;
    final isLive = c.status == 'live';
    final isEnded = c.isEnded;

    return GestureDetector(
      onTap: () => context.push('/competitions/${c.id}'),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: isLive
              ? Border.all(color: AppColors.success, width: 1.5)
              : null,
          boxShadow: [
            BoxShadow(
              color: AppColors.textPrimary.withValues(alpha: 0.04),
              blurRadius: 12,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Banner
            if (c.bannerUrl != null)
              ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
                child: Image.network(
                  c.bannerUrl!,
                  height: 110,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),

            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Status chip + org name
                  Row(
                    children: [
                      if (isLive)
                        const _StatusChip(
                          label: '● LIVE',
                          color: AppColors.success,
                        )
                      else if (isEnded)
                        const _StatusChip(
                          label: 'ENDED',
                          color: AppColors.textMuted,
                        )
                      else
                        const _StatusChip(
                          label: 'UPCOMING',
                          color: AppColors.info,
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          c.orgName ?? '',
                          style: AppTextStyles.caption,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Title
                  Text(c.title,
                      style: AppTextStyles.headingSmall
                          .copyWith(fontSize: 15)),
                  const SizedBox(height: 10),

                  // Meta row
                  Row(
                    children: [
                      _MetaChip(
                          icon: Icons.timer_outlined,
                          label: c.durationLabel),
                      const SizedBox(width: 8),
                      _MetaChip(
                          icon: Icons.quiz_outlined,
                          label: '${c.questionCount} Q'),
                      const SizedBox(width: 8),
                      _MetaChip(
                          icon: Icons.people_outline_rounded,
                          label: '${c.participantCount}'),
                      if (c.visibility == 'invite_only') ...[
                        const SizedBox(width: 8),
                        const _MetaChip(
                            icon: Icons.lock_outline_rounded,
                            label: 'Invite only'),
                      ],
                    ],
                  ),

                  // Time until start
                  if (c.timeUntilStart != null) ...[
                    const SizedBox(height: 10),
                    _CountdownBadge(duration: c.timeUntilStart!),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  const _StatusChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: AppTextStyles.overline.copyWith(color: color),
        ),
      );
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  const _MetaChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: AppColors.textMuted),
          const SizedBox(width: 3),
          Text(label, style: AppTextStyles.caption),
        ],
      );
}

class _CountdownBadge extends StatelessWidget {
  final Duration duration;
  const _CountdownBadge({required this.duration});

  String _format(Duration d) {
    if (d.inDays > 0) return 'Starts in ${d.inDays}d ${d.inHours.remainder(24)}h';
    if (d.inHours > 0) return 'Starts in ${d.inHours}h ${d.inMinutes.remainder(60)}m';
    if (d.inMinutes > 0) return 'Starts in ${d.inMinutes}m';
    return 'Starting soon';
  }

  @override
  Widget build(BuildContext context) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.access_time_rounded,
                size: 12, color: AppColors.warning),
            const SizedBox(width: 4),
            Text(_format(duration),
                style: AppTextStyles.caption
                    .copyWith(color: AppColors.warning,
                        fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

class _CodeEntryBar extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onSubmit;
  const _CodeEntryBar(
      {required this.controller, required this.onSubmit});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              textCapitalization: TextCapitalization.characters,
              style: AppTextStyles.bodyMedium
                  .copyWith(letterSpacing: 2, fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                hintText: 'Enter invite code',
                hintStyle: AppTextStyles.bodySmall,
                prefixIcon: const Icon(Icons.tag_rounded,
                    color: AppColors.primary, size: 18),
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 12),
              ),
              onSubmitted: (v) {
                if (v.trim().isNotEmpty) onSubmit(v.trim().toUpperCase());
              },
            ),
          ),
          const SizedBox(width: 10),
          ElevatedButton(
            onPressed: () {
              final code = controller.text.trim().toUpperCase();
              if (code.isNotEmpty) onSubmit(code);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.symmetric(
                  horizontal: 20, vertical: 13),
            ),
            child: const Text('Join'),
          ),
        ],
      );
}

class _ErrorRetry extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorRetry({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: AppColors.error, size: 40),
              const SizedBox(height: 12),
              const Text('Something went wrong',
                  style: AppTextStyles.labelLarge),
              const SizedBox(height: 6),
              Text(message,
                  style: AppTextStyles.bodySmall,
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              TextButton(
                  onPressed: onRetry, child: const Text('Try again')),
            ],
          ),
        ),
      );
}
