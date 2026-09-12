import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../models/challenge_models.dart';
import '../providers/challenge_provider.dart';

class ChallengeInviteScreen extends ConsumerStatefulWidget {
  final String sessionId;

  const ChallengeInviteScreen({
    super.key,
    required this.sessionId,
  });

  @override
  ConsumerState<ChallengeInviteScreen> createState() =>
      _ChallengeInviteScreenState();
}

class _ChallengeInviteScreenState extends ConsumerState<ChallengeInviteScreen> {
  Timer? _ticker;
  bool _handlingAction = false;
  int _tickCount = 0;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(challengeProvider.notifier).loadInvite(widget.sessionId),
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      _tickCount++;
      // Poll every 5 seconds as a fallback in case the realtime event is missed.
      if (_tickCount % 5 == 0) {
        final session = ref.read(challengeProvider).session;
        if (session != null && session.status == 'pending') {
          ref
              .read(challengeProvider.notifier)
              .refreshSession(widget.sessionId);
        }
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    ref.read(challengeProvider.notifier).unsubscribe();
    super.dispose();
  }

  Future<void> _accept() async {
    if (_handlingAction) return;
    setState(() => _handlingAction = true);
    try {
      await ref
          .read(challengeProvider.notifier)
          .acceptChallenge(widget.sessionId);
      if (mounted) ref.invalidate(activeChallengesProvider);
      // Navigation is handled by ref.listen below when session status → 'active'.
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _handlingAction = false);
    }
  }

  Future<void> _decline() async {
    if (_handlingAction) return;
    setState(() => _handlingAction = true);
    try {
      await ref
          .read(challengeProvider.notifier)
          .declineChallenge(widget.sessionId);
      if (mounted) {
        context.popOr(AppRoutes.social);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Challenge declined.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _handlingAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ChallengeState>(challengeProvider, (previous, next) {
      final session = next.session;
      if (session == null || !mounted) return;
      // Only navigate on the first transition to 'active' to avoid double-navigation
      // when both the Realtime callback and acceptChallenge's state update fire.
      if (session.status == 'active' &&
          previous?.session?.status != 'active') {
        context.go('/challenge/live/${session.id}');
      } else if (session.status == 'completed') {
        context.go('/challenge/result/${session.id}');
      }
    });

    final state = ref.watch(challengeProvider);
    final session = state.session;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Accept Challenge'),
      ),
      body: state.loading && session == null
          ? const Center(child: CircularProgressIndicator())
          : session == null
              ? _InviteError(
                  message: state.error ?? 'Could not load challenge.')
              : _InviteBody(
                  session: session,
                  actionLoading: _handlingAction,
                  onAccept: session.isExpired ? null : _accept,
                  onDecline: session.status == 'pending' ? _decline : null,
                ),
    );
  }
}

class _InviteBody extends StatelessWidget {
  final ChallengeSession session;
  final bool actionLoading;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;

  const _InviteBody({
    required this.session,
    required this.actionLoading,
    required this.onAccept,
    required this.onDecline,
  });

  @override
  Widget build(BuildContext context) {
    final challengerName = session.challengerName ?? 'Your friend';
    final secondsLeft = session.secondsUntilExpiry ?? 240;
    final expired = session.isExpired;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      expired ? 'Invite expired' : 'Live challenge invite',
                      style: AppTextStyles.labelMedium
                          .copyWith(color: Colors.white),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '$challengerName challenged you',
                    style: AppTextStyles.headingLarge.copyWith(
                      color: Colors.white,
                      fontSize: 28,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    expired
                        ? 'This invite expired before it was accepted.'
                        : 'The 4-minute accept window starts as soon as you open the invite. Jump in and race for the higher score.',
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: Colors.white.withValues(alpha: 0.92),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _InfoCard(
              title: 'Topic',
              value: session.displayTopic,
              icon: session.materialId == null
                  ? Icons.lightbulb_outline_rounded
                  : Icons.description_outlined,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'Questions',
                    value: '${session.questionCount}',
                    icon: Icons.quiz_rounded,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _StatTile(
                    label: 'Time / question',
                    value: '${session.timePerQuestion}s',
                    icon: Icons.timer_outlined,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _StatTile(
              label: expired ? 'Invite expired' : 'Accept window closes in',
              value: expired ? 'Closed' : _formatSeconds(secondsLeft),
              icon: Icons.hourglass_top_rounded,
              accent: expired ? AppColors.error : AppColors.warning,
            ),
            const SizedBox(height: 28),
            if (session.status == 'declined')
              const _StatusBanner(
                text: 'This challenge was already declined.',
                color: AppColors.textSecondary,
              )
            else if (expired)
              const _StatusBanner(
                text: 'Invite expired after 4 minutes.',
                color: AppColors.error,
              )
            else if (session.status == 'active')
              const _StatusBanner(
                text: 'Challenge is live now. Jump in.',
                color: AppColors.success,
              ),
            if (session.status == 'pending' && !expired) ...[
              ExamSaverButton(
                label: 'Accept Challenge',
                icon: Icons.bolt_rounded,
                loading: actionLoading,
                onTap: onAccept,
              ),
              const SizedBox(height: 12),
              ExamSaverButton(
                label: 'Decline',
                variant: ExamSaverButtonVariant.ghost,
                onTap: actionLoading ? null : onDecline,
              ),
            ] else ...[
              ExamSaverButton(
                label: session.status == 'active' ? 'Join Live Match' : 'Back',
                onTap: () {
                  if (session.status == 'active') {
                    context.go('/challenge/live/${session.id}');
                  } else {
                    context.popOr(AppRoutes.social);
                  }
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;

  const _InfoCard({
    required this.title,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppColors.primary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTextStyles.overline),
                const SizedBox(height: 4),
                Text(value, style: AppTextStyles.headingSmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color accent;

  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
    this.accent = AppColors.primary,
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
          Icon(icon, color: accent, size: 18),
          const SizedBox(height: 14),
          Text(label, style: AppTextStyles.bodySmall),
          const SizedBox(height: 4),
          Text(value, style: AppTextStyles.headingMedium),
        ],
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final String text;
  final Color color;

  const _StatusBanner({
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Text(
        text,
        style: AppTextStyles.bodyMedium.copyWith(color: color),
      ),
    );
  }
}

class _InviteError extends StatelessWidget {
  final String message;

  const _InviteError({required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style:
              AppTextStyles.bodyMedium.copyWith(color: AppColors.textSecondary),
        ),
      ),
    );
  }
}

String _formatSeconds(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  final minutes = safe ~/ 60;
  final remainder = safe % 60;
  return '$minutes:${remainder.toString().padLeft(2, '0')}';
}
