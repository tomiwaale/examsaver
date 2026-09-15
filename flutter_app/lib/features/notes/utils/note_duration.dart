/// Duration and quota arithmetic for recorded notes.
///
/// Kept pure and free of Flutter so the rules that decide whether a student
/// can start recording — and what they are told about it — can be tested
/// without pumping a widget. Every one of these is a rule about money on the
/// other side of the wire.
library;

import 'package:intl/intl.dart';

/// The name a recording gets when the student doesn't give it one.
///
/// Neutral on purpose — a lecture, a ward round and a revision group all land
/// here, and guessing wrong is worse than not guessing. Carries the time as
/// well as the date so two recordings on one day are told apart in the list
/// without opening them; the detail screen lets them rename it.
String defaultRecordingTitle(DateTime at) =>
    'Recording · ${DateFormat('d MMM, HH:mm').format(at)}';

/// A three-hour recording formatted as `3:00:00`, a short one as `04:32`.
///
/// Hours only appear once there are hours, so the common case stays compact
/// and the timer doesn't jump width mid-recording for most recordings.
String formatElapsed(Duration d) {
  final seconds = d.inSeconds;
  final hh = seconds ~/ 3600;
  final mm = (seconds % 3600) ~/ 60;
  final ss = seconds % 60;

  String two(int n) => n.toString().padLeft(2, '0');
  return hh > 0 ? '$hh:${two(mm)}:${two(ss)}' : '${two(mm)}:${two(ss)}';
}

/// "1 hr 12 min" — for a finished note in a list, where precision to the
/// second is noise.
String formatNoteLength(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours hr' : '$hours hr $rest min';
}

/// How long this student may still record, or null when uncapped.
///
/// Mirrors `SubscriptionState.noteMinutesRemaining` but in seconds, because
/// that is the unit the recorder counts in and the unit the server bills in.
int? remainingRecordingSeconds({
  required int capMinutes,
  required int usedSeconds,
}) {
  if (capMinutes == -1) return null;
  final remaining = (capMinutes * 60) - usedSeconds;
  return remaining < 0 ? 0 : remaining;
}

/// Whether the record button should even be tappable.
bool canStartRecording({required int capMinutes, required int usedSeconds}) {
  final remaining =
      remainingRecordingSeconds(capMinutes: capMinutes, usedSeconds: usedSeconds);
  // A cap with under a minute left is spent: the server rounds up to whole
  // minutes when it bills, so starting would only earn a 402.
  return remaining == null || remaining >= 60;
}

/// The hard ceiling on one recording, mirroring `note_max_duration_seconds`.
const int kMaxRecordingSeconds = 3 * 60 * 60;

/// Where a recording must stop: the plan's remaining budget, or the per-
/// recording ceiling, whichever comes first.
int effectiveLimitSeconds({required int? remainingSeconds}) {
  if (remainingSeconds == null) return kMaxRecordingSeconds;
  return remainingSeconds < kMaxRecordingSeconds
      ? remainingSeconds
      : kMaxRecordingSeconds;
}

/// Whether to warn that the budget is nearly gone.
///
/// Fires from 80% of the limit onward. The caller is responsible for showing
/// it once — this only answers "are we in the window", because a predicate
/// that remembers is a predicate that can't be tested.
bool shouldWarnNearLimit({
  required Duration elapsed,
  required int limitSeconds,
}) {
  if (limitSeconds <= 0) return false;
  return elapsed.inSeconds >= (limitSeconds * 0.8);
}

/// How many upload parts a recording of this size needs.
///
/// A three-hour recording is ~43 MB, which no single request survives through
/// Railway's proxy — and splitting it means a drop on a weak connection costs
/// one part rather than the whole recording.
int partCountForBytes(int byteSize, {int partBytes = 5 * 1024 * 1024}) {
  if (byteSize <= 0) return 1;
  return ((byteSize + partBytes - 1) ~/ partBytes).clamp(1, 1000);
}
