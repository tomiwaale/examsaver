/// The native recorder: writes one .m4a to disk and hands back its path.
library;

import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'note_recorder.dart';

const bool kRecordingSupported = true;

NoteRecorder makeNoteRecorder() => _IoNoteRecorder();

/// Where a recording lives until it has been uploaded.
///
/// Application Support, deliberately — not the two obvious alternatives.
/// Temporary is swept by the OS between launches, which would quietly delete a
/// recording still waiting for wifi. Documents is visible in the iOS Files app
/// and backed up to iCloud, which is the wrong place for clinical audio.
Future<Directory> recordingsDirectory() async {
  final base = await getApplicationSupportDirectory();
  final dir = Directory('${base.path}/recordings');
  if (!dir.existsSync()) {
    await dir.create(recursive: true);
  }
  return dir;
}

Future<File> recordingFile(String clientNoteId) async {
  final dir = await recordingsDirectory();
  return File('${dir.path}/$clientNoteId.m4a');
}

class _IoNoteRecorder implements NoteRecorder {
  final AudioRecorder _recorder = AudioRecorder();
  final Stopwatch _stopwatch = Stopwatch();

  String? _clientNoteId;
  String? _path;
  StreamSubscription<Amplitude>? _amplitudeSub;
  final StreamController<double> _amplitude = StreamController<double>.broadcast();

  @override
  Future<bool> hasPermission() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  @override
  Future<void> start(String clientNoteId) async {
    final file = await recordingFile(clientNoteId);
    _clientNoteId = clientNoteId;
    _path = file.path;

    await _recorder.start(kRecordingConfig, path: file.path);

    _stopwatch
      ..reset()
      ..start();

    _amplitudeSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 200))
        .listen((a) {
      if (_amplitude.isClosed) return;
      // `current` is dBFS: 0 is clipping, about -60 is silence. Map onto 0..1
      // so the waveform doesn't need to know about decibels.
      final normalised = ((a.current + 60) / 60).clamp(0.0, 1.0);
      _amplitude.add(normalised);
    }, onError: (Object _) {
      // Amplitude is decoration. Losing it must never stop a recording.
    });
  }

  @override
  Future<void> pause() async {
    await _recorder.pause();
    _stopwatch.stop();
  }

  @override
  Future<void> resume() async {
    await _recorder.resume();
    _stopwatch.start();
  }

  @override
  Future<RecordingHandle> stop() async {
    final returnedPath = await _recorder.stop();
    _stopwatch.stop();
    await _amplitudeSub?.cancel();
    _amplitudeSub = null;

    final path = returnedPath ?? _path;
    if (path == null || _clientNoteId == null) {
      throw StateError('Recorder was stopped before it was started.');
    }

    final file = File(path);
    // Measured, not assumed: this is the number the upload splits into parts
    // and the size check trusts.
    final size = file.existsSync() ? await file.length() : 0;

    return RecordingHandle(
      clientNoteId: _clientNoteId!,
      duration: _stopwatch.elapsed,
      filePath: path,
      byteSize: size,
    );
  }

  @override
  Future<void> cancel() async {
    await _amplitudeSub?.cancel();
    _amplitudeSub = null;
    try {
      await _recorder.cancel();
    } catch (_) {
      // Already stopped; the delete below is what matters.
    }
    _stopwatch
      ..stop()
      ..reset();

    final path = _path;
    if (path != null) {
      try {
        final file = File(path);
        if (file.existsSync()) await file.delete();
      } catch (_) {
        // A discarded take that outlives us is swept on next launch.
      }
    }
    _path = null;
    _clientNoteId = null;
  }

  @override
  Stream<double> get amplitude => _amplitude.stream;

  @override
  Duration get elapsed => _stopwatch.elapsed;

  @override
  bool get isRecording => _stopwatch.isRunning || _path != null;

  @override
  bool get isPaused => _path != null && !_stopwatch.isRunning;

  @override
  Future<void> dispose() async {
    await _amplitudeSub?.cancel();
    await _amplitude.close();
    await _recorder.dispose();
  }
}
