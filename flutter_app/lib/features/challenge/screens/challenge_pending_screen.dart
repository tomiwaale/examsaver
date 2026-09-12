import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../models/challenge_models.dart';
import '../providers/challenge_provider.dart';

class ChallengePendingScreen extends ConsumerStatefulWidget {
  final String sessionId;

  const ChallengePendingScreen({
    super.key,
    required this.sessionId,
  });

  @override
  ConsumerState<ChallengePendingScreen> createState() =>
      _ChallengePendingScreenState();
}

class _ChallengePendingScreenState
    extends ConsumerState<ChallengePendingScreen> {
  Timer? _ticker;
  int _tickCount = 0;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref
          .read(challengeProvider.notifier)
          .watchPendingSession(widget.sessionId),
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      _tickCount++;
      // Poll the backend every 5 seconds as a fallback in case the realtime
      // event is missed (e.g. subscription not yet established, network blip).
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

  @override
  Widget build(BuildContext context) {
    ref.listen<ChallengeState>(challengeProvider, (previous, next) {
      final session = next.session;
      if (session == null || !mounted) return;
      if (session.status == 'active') {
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
        title: const Text('Challenge Sent'),
      ),
      body: state.loading && session == null
          ? const Center(child: CircularProgressIndicator())
          : session == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      state.error ?? 'Could not load challenge status.',
                      textAlign: TextAlign.center,
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                )
              : _PendingBody(
                  session: session,
                  // Generation runs after the session row is written, so a
                  // backend failure leaves a pending invite with no questions.
                  questionsMissing:
                      session.status == 'pending' && state.questions.isEmpty,
                  busy: state.loading,
                  onCancel: () => _cancel(session),
                  onRetry: _retryGeneration,
                ),
    );
  }

  Future<void> _retryGeneration() async {
    try {
      await ref
          .read(challengeProvider.notifier)
          .retryQuestionGeneration(widget.sessionId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Questions are ready — your friend can start now.'),
          backgroundColor: AppColors.success,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'send-challenge', action: 'build the questions')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _cancel(ChallengeSession session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this challenge?'),
        content: Text(
          '${session.opponentName ?? 'Your friend'} won\'t be able to accept it '
          'anymore. This can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep waiting'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Cancel challenge',
                style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(challengeProvider.notifier).cancelChallenge(session.id);
      if (mounted) {
        ref.invalidate(activeChallengesProvider);
        context.go('/social');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'cancel-challenge', action: 'cancel the challenge')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }
}

class _PendingBody extends StatelessWidget {
  final ChallengeSession session;
  final bool questionsMissing;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  const _PendingBody({
    required this.session,
    required this.questionsMissing,
    required this.busy,
    required this.onCancel,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final opponentName = session.opponentName ?? 'your friend';
    final secondsLeft = session.secondsUntilExpiry;

    final (headline, detail, accent) = switch (session.status) {
      _ when questionsMissing => (
          'Questions didn\'t generate',
          'The invite reached $opponentName, but building the questions failed, '
              'so nobody can start it yet. Retry, or cancel and send a new one.',
          AppColors.error
        ),
      'active' => (
          'Match accepted',
          '$opponentName is in. Both of you can start answering now.',
          AppColors.success
        ),
      'declined' => (
          'Challenge declined',
          '$opponentName passed on this one.',
          AppColors.textSecondary
        ),
      'expired' => (
          'Invite expired',
          'They opened the invite, but the 4-minute accept window ran out.',
          AppColors.error
        ),
      _ when !session.hasBeenSeen => (
          'Waiting for $opponentName',
          'We\'re still nudging them. Their 4-minute accept window starts the moment they open the invite.',
          AppColors.warning
        ),
      _ => (
          'Waiting for $opponentName',
          'They have ${_formatSeconds(secondsLeft ?? 0)} left to accept the challenge.',
          AppColors.warning
        ),
    };

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent.withValues(alpha: 0.1),
                    ),
                    child: Icon(
                      session.status == 'pending'
                          ? Icons.hourglass_top_rounded
                          : session.status == 'active'
                              ? Icons.bolt_rounded
                              : Icons.flag_rounded,
                      color: accent,
                      size: 42,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    headline,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.headingLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    detail,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _PendingStatRow(session: session, secondsLeft: secondsLeft),
            const Spacer(),
            if (session.status == 'active')
              ExamSaverButton(
                label: 'Enter Live Match',
                icon: Icons.play_arrow_rounded,
                onTap: () => context.go('/challenge/live/${session.id}'),
              )
            else if (session.status == 'pending') ...[
              if (questionsMissing) ...[
                ExamSaverButton(
                  label: 'Retry building questions',
                  icon: Icons.refresh_rounded,
                  loading: busy,
                  onTap: busy ? null : onRetry,
                ),
                const SizedBox(height: 12),
              ],
              ExamSaverButton(
                label: 'Cancel challenge',
                icon: Icons.close_rounded,
                variant: ExamSaverButtonVariant.outline,
                onTap: onCancel,
              ),
              const SizedBox(height: 12),
              ExamSaverButton(
                label: 'Back to Social',
                variant: ExamSaverButtonVariant.ghost,
                onTap: () => context.go('/social'),
              ),
            ] else
              ExamSaverButton(
                label: 'Back to Social',
                onTap: () => context.go('/social'),
              ),
          ],
        ),
      ),
    );
  }
}

class _PendingStatRow extends StatelessWidget {
  final ChallengeSession session;
  final int? secondsLeft;

  const _PendingStatRow({
    required this.session,
    required this.secondsLeft,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _PendingStatTile(
            label: 'Topic',
            value: session.displayTopic,
            icon: session.materialId == null
                ? Icons.lightbulb_outline_rounded
                : Icons.description_outlined,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _PendingStatTile(
            label: session.status == 'pending' ? 'Window' : 'Timer',
            value: session.status == 'pending'
                ? (secondsLeft == null
                    ? 'Starts on open'
                    : _formatSeconds(secondsLeft!))
                : '${session.timePerQuestion}s',
            icon: session.status == 'pending' && secondsLeft == null
                ? Icons.visibility_outlined
                : Icons.timer_outlined,
          ),
        ),
      ],
    );
  }
}

class _PendingStatTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _PendingStatTile({
    required this.label,
    required this.value,
    required this.icon,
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
          Icon(icon, color: AppColors.primary, size: 18),
          const SizedBox(height: 14),
          Text(label, style: AppTextStyles.bodySmall),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.headingSmall,
          ),
        ],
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
