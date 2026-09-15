/// The web stand-in for the recorder.
///
/// Recording is mobile-only for now, on purpose. Almost nobody records a
/// lecture or a ward round on a laptop, and the browser path has real problems
/// worth solving only if somebody actually wants it: `record` on web ignores
/// the file path and hands back a `blob:` URL, there is no filesystem to queue
/// a recording on when the wifi drops, and `dart:io` is stubbed out so every
/// size check silently reads zero. That last one is exactly how the voice-note feature this replaces
/// ended up uploading files that were never there.
///
/// So web fails loudly and early rather than half-working. The record screen
/// checks [kRecordingSupported] and tells the student to use their phone.
library;

import 'dart:async';

import 'note_recorder.dart';

const bool kRecordingSupported = false;

NoteRecorder makeNoteRecorder() => _UnsupportedNoteRecorder();

class _UnsupportedNoteRecorder implements NoteRecorder {
  Never _unsupported() => throw UnsupportedError(
        'Recording is only available in the ExamSaver mobile app.',
      );

  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<void> start(String clientNoteId) async => _unsupported();

  @override
  Future<void> pause() async => _unsupported();

  @override
  Future<void> resume() async => _unsupported();

  @override
  Future<RecordingHandle> stop() async => _unsupported();

  @override
  Future<void> cancel() async {}

  @override
  Stream<double> get amplitude => const Stream<double>.empty();

  @override
  Duration get elapsed => Duration.zero;

  @override
  bool get isRecording => false;

  @override
  bool get isPaused => false;

  @override
  Future<void> dispose() async {}
}
