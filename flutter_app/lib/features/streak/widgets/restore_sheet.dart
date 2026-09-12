import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../providers/freeze_provider.dart';
import '../providers/restore_provider.dart';

// ── Entry point ───────────────────────────────────────────────────────────────

/// Offers to buy back the streak this user most recently lost.
///
/// Deliberately a separate sheet from the freeze sheet: a freeze is a decision
/// about a streak that is still alive, and mixing the two would put "protect
/// it" and "it's already gone" behind the same button.
/// Returns [RestoreSheetExit.useFreeze] when the user chose the cheaper freeze
/// instead, which the caller is expected to honour by opening the freeze sheet.
Future<RestoreSheetExit?> showRestoreSheet({
  required BuildContext context,
  required WidgetRef ref,
}) {
  return showModalBottomSheet<RestoreSheetExit>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _RestoreSheet(),
  );
}

enum RestoreSheetExit { useFreeze, studyNow }

// ── Sheet ─────────────────────────────────────────────────────────────────────

class _RestoreSheet extends ConsumerStatefulWidget {
  const _RestoreSheet();

  @override
  ConsumerState<_RestoreSheet> createState() => _RestoreSheetState();
}

class _RestoreSheetState extends ConsumerState<_RestoreSheet> {
  bool _restoring = false;
  RestoreResult? _restored;

  Future<void> _restore(RestoreState state) async {
    if (_restoring) return;

    // Plan gate first, so a free user sees the paywall rather than a refusal.
    if (state.isLocked) {
      final allowed = await UpgradeGuard.checkStreakRestore(context, ref);
      if (!allowed || !mounted) return;
    }

    setState(() => _restoring = true);

    try {
      final result = await restoreStreak(ref);
      if (mounted) {
        setState(() {
          _restored = result;
          _restoring = false;
        });
      }
    } on StreakNotRestorableException catch (e) {
      if (mounted) {
        setState(() => _restoring = false);
        _snack(e.toString());
      }
    } catch (e) {
      if (mounted) {
        setState(() => _restoring = false);
        _snack(friendlyError(e,
            context: 'restore-streak', action: 'restore your streak'));
      }
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(restoreStateProvider);

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 32),
      child: SafeArea(
        top: false,
        child: async.when(
          loading: () => const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
          error: (e, _) => SizedBox(
            height: 200,
            child: Center(
              child: Text('Error loading streak status',
                  style: AppTextStyles.bodyMedium
                      .copyWith(color: AppColors.error)),
            ),
          ),
          data: _buildContent,
        ),
      ),
    );
  }

  Widget _buildContent(RestoreState state) {
    final result = _restored;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 28),
        _StreakMedallion(
          streak: result?.restoredStreak ?? state.lostStreak ?? 0,
          restored: result != null,
          locked: result == null && state.isLocked,
        ),
        const SizedBox(height: 24),
        if (result != null)
          _buildDoneText(result)
        else
          _buildOfferText(state),
        const SizedBox(height: 28),
        if (result != null)
          ExamSaverButton(
            label: result.needsStudyToday ? 'Study now' : 'Done',
            variant: result.needsStudyToday
                ? ExamSaverButtonVariant.primary
                : ExamSaverButtonVariant.outline,
            onTap: () => Navigator.of(context)
                .pop(result.needsStudyToday ? RestoreSheetExit.studyNow : null),
          )
        else
          _buildOfferAction(state),
      ],
    );
  }

  // ── Before ────────────────────────────────────────────────────────────────

  Widget _buildOfferText(RestoreState state) {
    final lost = state.lostStreak ?? 0;

    if (!state.hasOffer) {
      return Column(
        children: [
          const Text('Nothing to restore', style: AppTextStyles.headingMedium),
          const SizedBox(height: 8),
          Text(
            const StreakNotRestorableException('nothing_to_restore').toString(),
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    if (state.isLocked) {
      return Column(
        children: [
          Text(
            'Your $lost-day streak is still recoverable',
            style: AppTextStyles.headingMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Restoring a broken streak is part of the paid plans. Upgrade in '
            'the next ${_daysLabel(state)} and this one picks up right where '
            'it left off.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    if (state.remaining == 0 && !state.isUnlimited) {
      return Column(
        children: [
          const Text('Out of restores', style: AppTextStyles.headingMedium),
          const SizedBox(height: 8),
          Text(
            const StreakNotRestorableException('no_restores_left').toString(),
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    final restoredTo = state.restoredTo ?? lost;
    final keeping = state.currentStreak;

    return Column(
      children: [
        Text(
          'Restore your $lost-day streak',
          style: AppTextStyles.headingMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          keeping > 0
              ? 'Your streak goes back to $restoredTo — the $lost days you '
                  'built before the break, plus the $keeping you have since. '
                  'The days you missed do not count.'
              : 'Your streak goes back to $lost, and today\'s session carries '
                  'it on. The days you missed do not count.',
          style:
              AppTextStyles.bodyMedium.copyWith(color: AppColors.textSecondary),
          textAlign: TextAlign.center,
        ),
        if (_freezeIsCheaper(state)) ...[
          const SizedBox(height: 10),
          Text(
            'You still have a streak freeze that covers this exact day — '
            'use that first and keep your restore.',
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.info),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 14),
        _MetaRow(
          left: 'Expires in ${_daysLabel(state)}',
          right: state.isUnlimited
              ? 'Unlimited restores'
              : '${state.remaining} left this month',
        ),
      ],
    );
  }

  Widget _buildOfferAction(RestoreState state) {
    if (!state.hasOffer || (state.remaining == 0 && !state.isUnlimited)) {
      return ExamSaverButton(
        label: 'Close',
        variant: ExamSaverButtonVariant.outline,
        onTap: () => Navigator.of(context).pop(),
      );
    }

    if (state.isLocked) {
      return ExamSaverButton(
        label: 'Upgrade and restore',
        icon: Icons.workspace_premium,
        onTap: () => _restore(state),
      );
    }

    // A freeze covers this same break out of a different allowance, so it goes
    // first and the restore becomes the fallback.
    if (_freezeIsCheaper(state)) {
      return Column(
        children: [
          ExamSaverButton(
            label: 'Use a freeze instead',
            icon: Icons.shield_rounded,
            onTap: () =>
                Navigator.of(context).pop(RestoreSheetExit.useFreeze),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _restoring ? null : () => _restore(state),
            child: Text(
              'Spend a restore anyway',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        ExamSaverButton(
          label: 'Restore my streak',
          icon: Icons.local_fire_department_rounded,
          loading: _restoring,
          onTap: _restoring ? null : () => _restore(state),
        ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Start fresh instead',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }

  /// True when the user still holds a freeze that would rescue this exact
  /// break. Both halves matter: the server says the break is coverable, the
  /// freeze provider says they have one to spend.
  bool _freezeIsCheaper(RestoreState state) {
    if (!state.freezeWouldCover) return false;
    final freeze = ref.watch(freezeStateProvider).valueOrNull;
    return freeze != null && freeze.hasFreeze && !freeze.isLocked;
  }

  // ── After ─────────────────────────────────────────────────────────────────

  Widget _buildDoneText(RestoreResult result) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.local_fire_department_rounded,
                color: AppColors.streakFire, size: 20),
            const SizedBox(width: 8),
            Text(
              '${result.restoredStreak}-day streak restored',
              style: AppTextStyles.headingMedium
                  .copyWith(color: AppColors.streakFire),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          result.needsStudyToday
              ? 'It is back, but not safe yet — finish a session today or it '
                  'breaks again tonight.'
              : 'You have already studied today, so it is safe. Keep going.',
          style:
              AppTextStyles.bodyMedium.copyWith(color: AppColors.textSecondary),
          textAlign: TextAlign.center,
        ),
        if (result.remaining >= 0) ...[
          const SizedBox(height: 14),
          _MetaRow(
            left: '${result.lostStreak} days recovered',
            right: '${result.remaining} restore'
                '${result.remaining == 1 ? '' : 's'} left this month',
          ),
        ],
      ],
    );
  }

  String _daysLabel(RestoreState state) {
    final days = state.daysLeft;
    if (days <= 1) return 'today';
    return '$days days';
  }
}

// ── Bits ──────────────────────────────────────────────────────────────────────

/// The lost streak number, shown greyed out before the restore and alight
/// after — the whole emotional point of the sheet in one widget.
class _StreakMedallion extends StatelessWidget {
  final int streak;
  final bool restored;
  final bool locked;

  const _StreakMedallion({
    required this.streak,
    required this.restored,
    required this.locked,
  });

  @override
  Widget build(BuildContext context) {
    final color = restored
        ? AppColors.streakFire
        : locked
            ? AppColors.textMuted
            : AppColors.textSecondary;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOut,
      width: 132,
      height: 132,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: restored ? 0.14 : 0.08),
        border: Border.all(
          color: color.withValues(alpha: restored ? 0.55 : 0.25),
          width: 2,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            locked
                ? Icons.lock_rounded
                : Icons.local_fire_department_rounded,
            color: color,
            size: 30,
          ),
          const SizedBox(height: 2),
          Text(
            '$streak',
            style: AppTextStyles.displayMedium.copyWith(color: color),
          ),
          Text(
            streak == 1 ? 'day' : 'days',
            style: AppTextStyles.labelSmall.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  final String left;
  final String right;

  const _MetaRow({required this.left, required this.right});

  @override
  Widget build(BuildContext context) {
    final style =
        AppTextStyles.labelSmall.copyWith(color: AppColors.textSecondary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(left, style: style),
          Text(right, style: style),
        ],
      ),
    );
  }
}
