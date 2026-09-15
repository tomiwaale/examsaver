/// The arithmetic behind "can this student start recording, and for how long".
///
/// The minutes cap is checked twice — here on the device before the microphone
/// opens, and again on the server before anything is transcribed. The two have
/// to agree, or a student records forty minutes of a lecture that the backend
/// was always going to refuse, and finds out only after the upload.
///
/// What must stay true:
///   * A cap that has run out stops the recording before it starts.
///   * An unlimited plan is never refused.
///   * A recording stops at the smaller of the plan's budget and the
///     three-hour ceiling, and never past what the student can pay for.
///   * A three-hour recording is split into enough parts to survive a proxy.
library;

import 'package:examsaver/features/notes/utils/note_duration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('how long a recording reads as', () {
    test('a short recording is minutes and seconds, with no empty hour slot', () {
      expect(formatElapsed(const Duration(minutes: 4, seconds: 32)), '04:32',
          reason: 'plenty of recordings never reach an hour — the timer should '
              'not carry a leading 0: for all of them');
    });

    test('an hour in, the timer grows an hours place', () {
      expect(formatElapsed(const Duration(hours: 1, minutes: 12, seconds: 5)),
          '1:12:05');
    });

    test('three hours reads as 3:00:00, not 180:00', () {
      expect(formatElapsed(const Duration(hours: 3)), '3:00:00',
          reason: 'the per-recording ceiling should be legible when it is hit');
    });

    test('a finished note is described in whole units, not seconds', () {
      expect(formatNoteLength(45), '45s');
      expect(formatNoteLength(90), '1 min');
      expect(formatNoteLength(3600), '1 hr');
      expect(formatNoteLength(4500), '1 hr 15 min');
    });
  });

  group('what is left of the month', () {
    test('an unlimited plan reports no remaining figure at all', () {
      expect(remainingRecordingSeconds(capMinutes: -1, usedSeconds: 999999),
          isNull,
          reason: 'null is what the UI reads as "do not show a budget"');
    });

    test('a fresh month has the whole cap', () {
      expect(remainingRecordingSeconds(capMinutes: 30, usedSeconds: 0), 1800);
    });

    test('an overspent account reports zero, never a negative', () {
      // Reconciliation against the provider's real duration can push usage
      // past the cap after the fact. A negative here would read as budget.
      expect(remainingRecordingSeconds(capMinutes: 30, usedSeconds: 2400), 0);
    });
  });

  group('whether the record button does anything', () {
    test('an unlimited plan can always start', () {
      expect(canStartRecording(capMinutes: -1, usedSeconds: 10000), isTrue);
    });

    test('a fresh free account can start', () {
      expect(canStartRecording(capMinutes: 30, usedSeconds: 0), isTrue);
    });

    test('under a minute left counts as spent', () {
      // The server bills in whole minutes, so starting with 40 seconds of
      // budget only earns a 402 after the recording already exists.
      expect(canStartRecording(capMinutes: 30, usedSeconds: 1760), isFalse,
          reason: 'better to refuse before they start than after');
    });

    test('exactly one minute left is still enough to start', () {
      expect(canStartRecording(capMinutes: 30, usedSeconds: 1740), isTrue);
    });
  });

  group('where a recording has to stop', () {
    test('an unlimited plan still stops at the per-recording ceiling', () {
      expect(effectiveLimitSeconds(remainingSeconds: null),
          kMaxRecordingSeconds,
          reason: 'three hours is the cap the backend enforces too');
    });

    test('a small budget stops the recording before the ceiling does', () {
      expect(effectiveLimitSeconds(remainingSeconds: 600), 600);
    });

    test('a budget larger than the ceiling does not extend it', () {
      expect(effectiveLimitSeconds(remainingSeconds: 100000),
          kMaxRecordingSeconds);
    });
  });

  group('warning before the budget runs out', () {
    test('stays quiet early on', () {
      expect(
        shouldWarnNearLimit(
            elapsed: const Duration(minutes: 5), limitSeconds: 1800),
        isFalse,
      );
    });

    test('fires at four fifths of the way through', () {
      expect(
        shouldWarnNearLimit(
            elapsed: const Duration(minutes: 24), limitSeconds: 1800),
        isTrue,
        reason: 'enough warning to wrap up, not so early it is noise',
      );
    });

    test('a zero limit never warns rather than warning forever', () {
      expect(
        shouldWarnNearLimit(elapsed: Duration.zero, limitSeconds: 0),
        isFalse,
      );
    });
  });

  group('splitting the upload', () {
    test('a short recording goes up in one piece', () {
      expect(partCountForBytes(2 * 1024 * 1024), 1);
    });

    test('an exact multiple does not gain a trailing empty part', () {
      expect(partCountForBytes(10 * 1024 * 1024), 2);
    });

    test('a three-hour recording is split into several parts', () {
      // ~43 MB at the bitrate the recorder uses. One request that size does
      // not survive Railway's proxy, which is the whole reason for parts.
      const threeHoursBytes = 43 * 1024 * 1024;
      expect(partCountForBytes(threeHoursBytes), greaterThan(5),
          reason: 'a dropped connection should cost one part, not the lot');
    });

    test('an empty recording still claims one part', () {
      expect(partCountForBytes(0), 1,
          reason: 'zero parts would make the complete call unsatisfiable');
    });
  });
}
