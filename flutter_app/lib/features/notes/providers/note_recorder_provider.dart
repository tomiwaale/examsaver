import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/error_messages.dart';
import '../../practice/providers/study_set_provider.dart'
    show UpgradeRequiredException;
import '../services/note_recorder.dart';
import '../services/note_uploader.dart';
import '../utils/note_duration.dart';
import 'notes_provider.dart';

enum RecordingPhase { idle, recording, paused, uploading, done, failed }

typedef RecordingLayoutState = ({
  RecordingPhase phase,
  Duration elapsed,
  double uploadProgress,
  String? noteId,
  String? error,
  Map<String, String>? upgradeRequired,
  bool warnedNearLimit,
});

class RecordingState {
  final RecordingPhase phase;
  final Duration elapsed;
  final double amplitude;

  /// 0..1 while [phase] is uploading.
  final double uploadProgress;

  final String? noteId;
  final String? error;

  /// A 402 from the server: out of minutes, with the copy the backend wrote.
  final Map<String, String>? upgradeRequired;

  /// True once we have warned that the budget is nearly spent, so the warning
  /// fires once rather than on every tick.
  final bool warnedNearLimit;

  const RecordingState({
    this.phase = RecordingPhase.idle,
    this.elapsed = Duration.zero,
    this.amplitude = 0,
    this.uploadProgress = 0,
    this.noteId,
    this.error,
    this.upgradeRequired,
    this.warnedNearLimit = false,
  });

  RecordingState copyWith({
    RecordingPhase? phase,
    Duration? elapsed,
    double? amplitude,
    double? uploadProgress,
    String? noteId,
    String? error,
    Map<String, String>? upgradeRequired,
    bool? warnedNearLimit,
  }) {
    return RecordingState(
      phase: phase ?? this.phase,
      elapsed: elapsed ?? this.elapsed,
      amplitude: amplitude ?? this.amplitude,
      uploadProgress: uploadProgress ?? this.uploadProgress,
      noteId: noteId ?? this.noteId,
      // Cleared on every copy unless passed again, like MaterialUploadState:
      // a stale error outliving the thing that caused it is worse than none.
      error: error,
      upgradeRequired: upgradeRequired,
      warnedNearLimit: warnedNearLimit ?? this.warnedNearLimit,
    );
  }

  bool get isActive =>
      phase == RecordingPhase.recording || phase == RecordingPhase.paused;

  /// Projection for the recording screen's main layout. The waveform reads
  /// amplitude separately, so 10 Hz meter samples don't rebuild the timer,
  /// controls, and status copy on every update.
  RecordingLayoutState get layoutState => (
        phase: phase,
        elapsed: elapsed,
        uploadProgress: uploadProgress,
        noteId: noteId,
        error: error,
        upgradeRequired: upgradeRequired,
        warnedNearLimit: warnedNearLimit,
      );
}

class NoteRecorderNotifier extends StateNotifier<RecordingState> {
  final Ref _ref;
  final NoteRecorder _recorder;

  Timer? _ticker;
  StreamSubscription<double>? _amplitudeSub;
  String? _clientNoteId;
  DateTime? _startedAt;

  /// Where this recording must stop: the plan's remaining budget, or the
  /// three-hour per-recording ceiling, whichever comes first.
  int _limitSeconds = kMaxRecordingSeconds;

  NoteRecorderNotifier(this._ref, this._recorder)
      : super(const RecordingState());

  static const _uuid = Uuid();

  /// Fired when the recording stops itself at the limit, so the screen can
  /// explain why rather than appearing to stop at random.
  void Function()? onAutoStopped;

  Future<bool> start({required int? remainingSeconds}) async {
    if (!await _recorder.hasPermission()) {
      state = state.copyWith(
        phase: RecordingPhase.failed,
        error: 'Microphone permission is needed to record.',
      );
      return false;
    }

    _limitSeconds = effectiveLimitSeconds(remainingSeconds: remainingSeconds);
    _clientNoteId = _uuid.v4();
    _startedAt = DateTime.now();

    try {
      await _recorder.start(_clientNoteId!);
    } catch (e) {
      state = state.copyWith(
        phase: RecordingPhase.failed,
        error: 'Could not start recording. Check the microphone and try again.',
      );
      return false;
    }

    state = const RecordingState(phase: RecordingPhase.recording);
    _amplitudeSub = _recorder.amplitude.listen((value) {
      if (!mounted) return;
      state = state.copyWith(amplitude: value);
    });
    _startTicker();
    return true;
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final elapsed = _recorder.elapsed;
      state = state.copyWith(
        elapsed: elapsed,
        warnedNearLimit: state.warnedNearLimit ||
            shouldWarnNearLimit(elapsed: elapsed, limitSeconds: _limitSeconds),
      );

      // Stop at the limit rather than letting a recording run past what the
      // student can actually afford to transcribe. The audio is kept either
      // way — running out of budget must never destroy a round.
      if (elapsed.inSeconds >= _limitSeconds) {
        unawaited(stopAndUpload(title: _defaultTitle()));
        onAutoStopped?.call();
      }
    });
  }

  Future<void> pause() async {
    await _recorder.pause();
    _ticker?.cancel();
    state = state.copyWith(phase: RecordingPhase.paused);
  }

  Future<void> resume() async {
    await _recorder.resume();
    _startTicker();
    state = state.copyWith(phase: RecordingPhase.recording);
  }

  Future<void> discard() async {
    _ticker?.cancel();
    await _amplitudeSub?.cancel();
    _amplitudeSub = null;
    await _recorder.cancel();
    state = const RecordingState();
  }

  Future<void> stopAndUpload({required String title, String? subjectId}) async {
    _ticker?.cancel();
    await _amplitudeSub?.cancel();
    _amplitudeSub = null;

    final RecordingHandle handle;
    try {
      handle = await _recorder.stop();
    } catch (e) {
      state = state.copyWith(
        phase: RecordingPhase.failed,
        error: 'That recording could not be saved.',
      );
      return;
    }

    if (handle.isEmpty) {
      state = state.copyWith(
        phase: RecordingPhase.failed,
        error: "We didn't capture any audio. Check the microphone isn't "
            'covered and try again.',
      );
      return;
    }

    state = state.copyWith(phase: RecordingPhase.uploading, uploadProgress: 0);

    try {
      final result = await NoteUploadService.upload(
        handle,
        title: title,
        recordedAt: _startedAt ?? DateTime.now(),
        subjectId: subjectId,
        onProgress: (p) {
          if (mounted) state = state.copyWith(uploadProgress: p);
        },
      );

      state = state.copyWith(
        phase: RecordingPhase.done,
        noteId: result.noteId,
        uploadProgress: 1,
      );
      unawaited(_ref.read(notesProvider.notifier).refresh());
    } on UpgradeRequiredException catch (e) {
      // The audio stays on the device. Losing a recorded round because the
      // meter ran out would be the worst possible moment to lose it.
      state = state.copyWith(
        phase: RecordingPhase.failed,
        upgradeRequired: {
          'reason': e.reason,
          'message': e.message,
        },
      );
    } on NoteUploadRefused catch (e) {
      state = state.copyWith(phase: RecordingPhase.failed, error: e.message);
    } catch (e, stack) {
      // The real reason never reached anyone: every failure became "check your
      // connection", including the ones that had nothing to do with the
      // network. Log it so `flutter run` shows what actually happened, and
      // only blame the connection when the connection is actually at fault.
      debugPrint('[note upload] failed: $e');
      debugPrintStack(stackTrace: stack, maxFrames: 8);
      state = state.copyWith(
        phase: RecordingPhase.failed,
        error: isNetworkError(e)
            ? 'That recording is saved but could not be sent. Check your '
                'connection and try again.'
            : 'That recording is saved, but something went wrong sending it. '
                'Try again in a moment.',
      );
    }
  }

  String _defaultTitle() => defaultRecordingTitle(_startedAt ?? DateTime.now());

  @override
  void dispose() {
    _ticker?.cancel();
    _amplitudeSub?.cancel();
    _recorder.dispose();
    super.dispose();
  }
}

final noteRecorderProvider =
    StateNotifierProvider.autoDispose<NoteRecorderNotifier, RecordingState>(
  (ref) => NoteRecorderNotifier(ref, createNoteRecorder()),
);
