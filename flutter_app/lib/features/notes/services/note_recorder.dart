/// Capturing a lecture, a ward round, or anything else worth studying from.
///
/// The recorder is behind an interface for one reason: a path is not a thing
/// that exists on every platform. The voice-note code this replaces took the
/// `blob:` URL that `record` returns on web, wrapped it in the `dart:io` stub's
/// `File`, and asked for its length — which the stub answers with `0`. The size
/// check then passed a file that was never there. So nothing in this feature
/// ever handles a bare path: [RecordingHandle] carries whichever of bytes or
/// path the platform actually has, plus a size that is real on both.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

import 'note_recorder_stub.dart'
    if (dart.library.io) 'note_recorder_io.dart';

/// What one finished recording is, before it becomes a note.
class RecordingHandle {
  /// Generated when recording starts and reused by every upload attempt. This
  /// is what stops a retry over bad wifi becoming a second charge.
  final String clientNoteId;

  final Duration duration;

  /// Native only — an absolute path under Application Support. Null on web.
  final String? filePath;

  /// Web only — the bytes read back from the MediaRecorder blob. Null natively.
  final Uint8List? bytes;

  /// Real on both platforms, unlike `File.lengthSync()` under the io stub.
  final int byteSize;

  final String mimeType;

  const RecordingHandle({
    required this.clientNoteId,
    required this.duration,
    this.filePath,
    this.bytes,
    required this.byteSize,
    this.mimeType = 'audio/mp4',
  });

  bool get isEmpty => byteSize <= 0;
}

abstract class NoteRecorder {
  Future<bool> hasPermission();

  /// Begin recording under [clientNoteId], which also names the file on disk.
  Future<void> start(String clientNoteId);

  Future<void> pause();
  Future<void> resume();

  /// Stop and hand back what was captured.
  Future<RecordingHandle> stop();

  /// Stop and throw the audio away — a discarded take.
  Future<void> cancel();

  /// 0..1, for the waveform. Silent platforms emit nothing.
  Stream<double> get amplitude;

  Duration get elapsed;
  bool get isRecording;
  bool get isPaused;

  Future<void> dispose();
}

NoteRecorder createNoteRecorder() => makeNoteRecorder();

/// Whether this platform can record at all. False on web — see the stub for
/// why that is a deliberate refusal rather than a gap.
bool get isRecordingSupported => kRecordingSupported;

/// The settings that make a long recording survive a weak connection.
///
/// `const RecordConfig()` — what the old voice-note sheet used — is 128 kbps
/// stereo at 44.1 kHz, which turns a three-hour recording into a ~170 MB
/// upload for no gain in what the model hears.
const RecordConfig kRecordingConfig = RecordConfig(
  // AAC-LC in an .m4a container: the one encoder every Android and iOS device
  // we ship to decodes in hardware, and one Deepgram accepts directly. Opus is
  // smaller but inconsistently available on older Androids, and wav at 16 kHz
  // is 1.9 MB/min — a three-hour round would be 340 MB.
  encoder: AudioEncoder.aacLc,
  // 16 kHz mono is what the speech model consumes anyway; anything above it is
  // bandwidth the student pays for and the provider discards.
  sampleRate: 16000,
  numChannels: 1,
  // ~240 KB/minute, so three hours is ~43 MB. 24 kbps is audibly worse on a
  // voice carrying across a lecture theatre or a ward; 64 kbps doubles the
  // upload for no measurable accuracy gain.
  bitRate: 32000,
  androidConfig: AndroidRecordConfig(
    // The platform's speech path: automatic gain control and noise suppression
    // tuned for a distant speaker in a noisy room — which is exactly a lecture
    // theatre, and exactly a ward.
    audioSource: AndroidAudioSource.voiceRecognition,
    // Without a foreground service Android kills the recorder when the screen
    // locks. A phone goes in a bag or a coat pocket for the length of a
    // lecture, so this is the difference between the feature working and
    // silently capturing four minutes. Requires the service declaration in
    // AndroidManifest.xml.
    service: AndroidService(
      title: 'Recording',
      content: 'ExamSaver is capturing audio for your notes.',
    ),
  ),
);
