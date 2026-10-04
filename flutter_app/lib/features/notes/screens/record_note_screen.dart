import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/services/haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../providers/note_recorder_provider.dart';
import '../services/note_recorder.dart';
import '../utils/note_duration.dart';
import '../widgets/note_consent_sheet.dart';
import '../widgets/recording_waveform.dart';

/// The recorder, full screen.
///
/// Reached from Home, the Materials tab and the recordings list. Opened as a
/// takeover rather than inside the shell: a student who has just sat down in a
/// lecture, or is following a consultant onto a ward, wants one button and no
/// tab bar.
class RecordNoteScreen extends ConsumerStatefulWidget {
  const RecordNoteScreen({super.key});

  @override
  ConsumerState<RecordNoteScreen> createState() => _RecordNoteScreenState();
}

class _RecordNoteScreenState extends ConsumerState<RecordNoteScreen> {
  bool _warned = false;
  bool _starting = false;

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    final notifier = ref.read(noteRecorderProvider.notifier);

    try {
      if (!isRecordingSupported) {
        _snack('Recording is only available in the ExamSaver mobile app.');
        return;
      }

      // Checked here rather than afterwards: a student who has run out should
      // find out before they start, not after a whole lecture and a failed
      // upload.
      if (!await UpgradeGuard.checkNoteMinutes(context, ref)) return;
      if (!mounted) return;

      if (!await NoteConsentSheet.ensureAccepted(context)) return;
      if (!mounted) return;

      final sub = ref.read(subscriptionProvider);
      final remainingSeconds = remainingRecordingSeconds(
        capMinutes: sub.limits.noteMinutesPerMonth,
        usedSeconds: sub.usage.noteSecondsUsed,
      );

      notifier.onAutoStopped = () {
        if (mounted) _snack('Recording stopped — you reached your limit.');
      };

      HapticService.lightTap();
      // No wakelock: the recording survives a locked screen through the Android
      // foreground service and the iOS audio background mode, both declared in
      // the platform manifests. Holding the screen on instead would drain the
      // battery across a 90-minute lecture and look odd at a bedside.
      await notifier.start(remainingSeconds: remainingSeconds);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _stop() async {
    HapticService.selection();
    await ref.read(noteRecorderProvider.notifier).stopAndUpload(
          title: defaultRecordingTitle(DateTime.now()),
        );
  }

  Future<void> _discard() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard this recording?'),
        content: const Text(
          "You can't record it again. This deletes the audio for good.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep recording'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(noteRecorderProvider.notifier).discard();
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(
      noteRecorderProvider.select((recording) => recording.layoutState),
    );
    final sub = ref.watch(subscriptionProvider);

    ref.listen(
      noteRecorderProvider.select((recording) => recording.layoutState),
      (prev, next) {
        if (next.phase == RecordingPhase.done && next.noteId != null) {
          context.pushReplacement('${AppRoutes.notes}/${next.noteId}');
          return;
        }
        if (next.warnedNearLimit && !_warned) {
          _warned = true;
          _snack('Getting close to your recording limit.');
        }
        final upgrade = next.upgradeRequired;
        if (upgrade != null) {
          UpgradeGuard.handleBackendUpgradeError(
            context,
            ref,
            reason: upgrade['reason'] ?? 'note_minutes_limit',
            message: upgrade['message'] ?? 'You are out of recording minutes.',
          );
        }
      },
    );

    final remaining = sub.noteMinutesRemaining;
    final isActive = state.phase == RecordingPhase.recording ||
        state.phase == RecordingPhase.paused;

    return PopScope(
      // A back gesture mid-round would otherwise throw the recording away.
      canPop: !isActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isActive) {
          _snack('Stop or discard the recording first.');
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                _Header(active: isActive),
                const Spacer(),
                _Timer(state: state),
                const SizedBox(height: 24),
                _RecordingWaveformConsumer(
                  active: state.phase == RecordingPhase.recording,
                ),
                const SizedBox(height: 16),
                _Status(
                  state: state,
                  remainingMinutes: remaining,
                  starting: _starting,
                ),
                const Spacer(),
                _Controls(
                  state: state,
                  starting: _starting,
                  onStart: _start,
                  onStop: _stop,
                  onDiscard: _discard,
                  onPause: () =>
                      ref.read(noteRecorderProvider.notifier).pause(),
                  onResume: () =>
                      ref.read(noteRecorderProvider.notifier).resume(),
                ),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final bool active;
  const _Header({required this.active});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed:
              active ? null : () => context.popOr(AppRoutes.notes),
          icon: const Icon(Icons.close_rounded),
          color: AppColors.textSecondary,
        ),
        const Spacer(),
        const Text('New recording', style: AppTextStyles.labelLarge),
        const Spacer(),
        const SizedBox(width: 48),
      ],
    );
  }
}

class _Timer extends StatelessWidget {
  final RecordingLayoutState state;
  const _Timer({required this.state});

  @override
  Widget build(BuildContext context) {
    return Text(
      formatElapsed(state.elapsed),
      style: AppTextStyles.displayLarge.copyWith(
        color: state.phase == RecordingPhase.recording
            ? AppColors.textPrimary
            : AppColors.textSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _RecordingWaveformConsumer extends ConsumerWidget {
  final bool active;

  const _RecordingWaveformConsumer({required this.active});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final amplitude = ref.watch(
      noteRecorderProvider.select((state) => state.amplitude),
    );
    return RecordingWaveform(amplitude: amplitude, active: active);
  }
}

class _Status extends StatelessWidget {
  final RecordingLayoutState state;
  final int? remainingMinutes;
  final bool starting;

  const _Status({
    required this.state,
    required this.remainingMinutes,
    required this.starting,
  });

  @override
  Widget build(BuildContext context) {
    final (String text, Color color) = starting
        ? ('Preparing microphone…', AppColors.primary)
        : switch (state.phase) {
            RecordingPhase.idle => (
                remainingMinutes == null
                    ? 'Tap to start recording'
                    : '$remainingMinutes minutes left this month',
                AppColors.textSecondary,
              ),
            RecordingPhase.recording => ('Recording', AppColors.error),
            RecordingPhase.paused => ('Paused', AppColors.warning),
            RecordingPhase.uploading => (
                'Uploading… ${(state.uploadProgress * 100).round()}%',
                AppColors.primary,
              ),
            RecordingPhase.done => ('Sent', AppColors.success),
            RecordingPhase.failed => (
                state.error ?? 'Something went wrong',
                AppColors.error,
              ),
          };

    return Column(
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: AppTextStyles.bodyMedium.copyWith(color: color),
        ),
        if (state.phase == RecordingPhase.uploading) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: state.uploadProgress,
              minHeight: 6,
              backgroundColor: AppColors.border,
            ),
          ),
        ],
      ],
    );
  }
}

class _Controls extends StatelessWidget {
  final RecordingLayoutState state;
  final bool starting;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onDiscard;
  final VoidCallback onPause;
  final VoidCallback onResume;

  const _Controls({
    required this.state,
    required this.starting,
    required this.onStart,
    required this.onStop,
    required this.onDiscard,
    required this.onPause,
    required this.onResume,
  });

  @override
  Widget build(BuildContext context) {
    if (starting) {
      return const SizedBox(
        width: 96,
        height: 96,
        child: CircularProgressIndicator(),
      );
    }

    if (state.phase == RecordingPhase.uploading) {
      return Text(
        'You can close the app — this keeps going.',
        textAlign: TextAlign.center,
        style: AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
      );
    }

    final isActive = state.phase == RecordingPhase.recording ||
        state.phase == RecordingPhase.paused;
    if (!isActive) {
      return Column(
        children: [
          _RecordButton(onTap: onStart),
          const SizedBox(height: 16),
          Text(
            'Records with the screen locked.',
            style:
                AppTextStyles.caption.copyWith(color: AppColors.textMuted),
          ),
        ],
      );
    }

    final paused = state.phase == RecordingPhase.paused;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _CircleAction(
              icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              label: paused ? 'Resume' : 'Pause',
              onTap: paused ? onResume : onPause,
            ),
            const SizedBox(width: 32),
            _CircleAction(
              icon: Icons.stop_rounded,
              label: 'Stop',
              filled: true,
              onTap: onStop,
            ),
            const SizedBox(width: 32),
            _CircleAction(
              icon: Icons.delete_outline_rounded,
              label: 'Discard',
              danger: true,
              onTap: onDiscard,
            ),
          ],
        ),
      ],
    );
  }
}

class _RecordButton extends StatelessWidget {
  final VoidCallback onTap;
  const _RecordButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: AppColors.primaryGradient,
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.28),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: const Icon(Icons.mic_rounded, size: 40, color: Colors.white),
      ),
    );
  }
}

class _CircleAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool filled;
  final bool danger;

  const _CircleAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filled = false,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.error : AppColors.primary;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: filled ? 72 : 56,
            height: filled ? 72 : 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: filled ? color : color.withValues(alpha: 0.10),
            ),
            child: Icon(
              icon,
              size: filled ? 32 : 24,
              color: filled ? Colors.white : color,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label,
            style: AppTextStyles.caption
                .copyWith(color: AppColors.textSecondary)),
      ],
    );
  }
}
