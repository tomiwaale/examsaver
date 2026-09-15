/// The recording settings, pinned.
///
/// The voice-note feature this replaces used `const RecordConfig()` — 128 kbps
/// stereo at 44.1 kHz. That turns a ninety-minute lecture into an ~85 MB
/// upload on campus wifi, for audio the speech model downsamples to 16 kHz
/// mono before it looks at it. Every value here is the difference between a
/// feature that works in a lecture theatre or a hospital basement and one that
/// does not, so none of them should drift without someone deciding to.
library;

import 'package:examsaver/features/notes/services/note_recorder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

void main() {
  group('what the recorder captures', () {
    test('records mono, because a second channel is discarded anyway', () {
      expect(kRecordingConfig.numChannels, 1);
    });

    test('records at 16 kHz, which is what the model consumes', () {
      expect(kRecordingConfig.sampleRate, 16000,
          reason: 'anything higher is bandwidth the student pays for and the '
              'provider throws away');
    });

    test('records AAC-LC, decoded in hardware everywhere we ship', () {
      expect(kRecordingConfig.encoder, AudioEncoder.aacLc,
          reason: 'opus is smaller but patchy on older Android; wav at this '
              'sample rate is ~1.9 MB per minute');
    });
  });

  group('what that costs to upload', () {
    /// Bytes for [minutes] at the configured bitrate.
    int sizeFor(int minutes) =>
        (kRecordingConfig.bitRate ~/ 8) * minutes * 60;

    test('ninety minutes stays a sane upload', () {
      expect(sizeFor(90) / (1024 * 1024), lessThan(25),
          reason: 'the old config would have made this ~85 MB');
    });

    test('a full three hours stays under the server ceiling', () {
      // The backend refuses an assembled recording over note_max_upload_mb,
      // which is 60. Going over it would fail after the whole upload.
      expect(sizeFor(180) / (1024 * 1024), lessThan(60));
    });
  });

  group('surviving a locked screen', () {
    test('asks Android for a foreground service', () {
      // Without one, Android stops the recorder when the screen locks and the
      // student finds out after the round, with nothing captured. The manifest
      // carries the matching service declaration and permissions.
      expect(kRecordingConfig.androidConfig.service, isNotNull,
          reason: 'a phone spends a long recording in a bag or a pocket');
      expect(kRecordingConfig.androidConfig.service!.title, isNotEmpty,
          reason: 'the notification needs something to say');
    });

    test('uses the speech audio source, not the raw mic', () {
      expect(
        kRecordingConfig.androidConfig.audioSource,
        AndroidAudioSource.voiceRecognition,
        reason: 'it enables the platform gain control and noise suppression '
            'tuned for a distant speaker in a noisy room',
      );
    });
  });
}
