/// Reading a note row, including rows written by an older build.
///
/// The notes write-up (migration 106) landed after recordings already existed,
/// so the app has to cope with rows that have no notes columns at all. Getting
/// that wrong is not a crash — it is worse: every old note shows a spinner
/// that never resolves, because the UI is waiting for a write-up nobody ever
/// queued.
library;

import 'package:examsaver/features/notes/models/note_model.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> row(Map<String, dynamic> overrides) => {
      'id': 'n1',
      'title': 'Pancreatitis lecture',
      'status': 'ready',
      'created_at': '2026-09-15T09:30:00Z',
      ...overrides,
    };

void main() {
  group('rows from before the write-up shipped', () {
    test('a missing notes_status is treated as settled, not pending', () {
      final note = NoteModel.fromJson(row({}));

      expect(note.notesPending, isFalse,
          reason: 'an old note has no write-up coming, so a spinner would '
              'never stop');
    });

    test('a missing notes_md simply means there are no notes', () {
      final note = NoteModel.fromJson(row({}));

      expect(note.hasNotes, isFalse);
      expect(note.notesEdited, isFalse);
    });
  });

  group('while the write-up is running', () {
    test('pending with nothing written yet is pending', () {
      final note = NoteModel.fromJson(row({'notes_status': 'pending'}));

      expect(note.notesPending, isTrue);
      expect(note.hasNotes, isFalse);
    });

    test('a transcript is usable before its notes exist', () {
      // The write-up runs after the note is already ready, on purpose: a model
      // outage should cost the notes, never the transcript.
      final note = NoteModel.fromJson(row({
        'status': 'ready',
        'transcript': 'The commonest cause is gallstones.',
        'notes_status': 'pending',
      }));

      expect(note.isReady, isTrue);
      expect(note.transcript, isNotEmpty);
      expect(note.notesPending, isTrue);
    });
  });

  group('when the write-up failed', () {
    test('reports failure so the tab can offer a retry', () {
      final note = NoteModel.fromJson(row({'notes_status': 'error'}));

      expect(note.notesFailed, isTrue);
    });

    test('an error with notes already on file is not a failure', () {
      // A rewrite that fails leaves the previous write-up in place. Showing
      // "couldn't write these up" over perfectly good notes would be a lie.
      final note = NoteModel.fromJson(row({
        'notes_status': 'error',
        'notes_md': '## Causes\n- Gallstones',
      }));

      expect(note.notesFailed, isFalse);
      expect(note.hasNotes, isTrue);
    });
  });

  group('whitespace is not content', () {
    test('notes of only blank space count as no notes', () {
      final note = NoteModel.fromJson(row({'notes_md': '   \n  '}));

      expect(note.hasNotes, isFalse,
          reason: 'otherwise the Notes tab renders an empty page with no way '
              'to ask for a rewrite');
    });
  });

  group('how long it was', () {
    test('prefers what the provider billed over what the device claimed', () {
      final note = NoteModel.fromJson(row({
        'declared_seconds': 600,
        'duration_seconds': 540,
      }));

      expect(note.bestKnownSeconds, 540);
    });

    test('falls back to the declared length while still in flight', () {
      final note = NoteModel.fromJson(row({
        'status': 'transcribing',
        'declared_seconds': 600,
        'duration_seconds': 0,
      }));

      expect(note.bestKnownSeconds, 600,
          reason: 'a list row should say "10 min", not "0s", while waiting');
    });
  });
}
