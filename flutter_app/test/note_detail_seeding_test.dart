/// Opening a note before its text exists, which is the normal case.
///
/// The recorder hands you straight to the note the moment the upload lands, so
/// the screen opens on a note that is still transcribing: no transcript, no
/// notes, both arriving a few seconds later by poll.
///
/// The first version of this screen seeded its controllers once, on that empty
/// note, and latched. The text then arrived and the controllers stayed empty —
/// so the first autosave, which an edit to the *title* is enough to trigger,
/// wrote those empty strings back over the real transcript and the real notes.
/// A student watched their lecture write itself up and then vanish.
///
/// What must stay true: never send a field the server has not filled in yet.
library;

import 'package:examsaver/features/notes/models/note_model.dart';
import 'package:examsaver/features/notes/providers/notes_provider.dart';
import 'package:examsaver/features/notes/screens/note_detail_screen.dart';
import 'package:examsaver/shared/widgets/examsaver_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

NoteModel note({
  String status = 'transcribing',
  String? transcript,
  String? notesMd,
  String notesStatus = 'pending',
  String title = 'Recording',
}) {
  return NoteModel.fromJson({
    'id': 'n1',
    'title': title,
    'status': status,
    'transcript': transcript,
    'notes_md': notesMd,
    'notes_status': notesStatus,
    'created_at': '2026-09-15T09:30:00Z',
    'duration_seconds': 720,
  });
}

/// Stands in for the real notifier so nothing touches Supabase, and records
/// exactly what the screen tried to write.
class FakeNotesNotifier extends NotesNotifier {
  FakeNotesNotifier(this.initial);

  final NoteModel initial;
  final List<Map<String, String?>> writes = [];

  @override
  Future<List<NoteModel>> build() async => [initial];

  void emit(NoteModel n) => state = AsyncData([n]);

  @override
  Future<void> save(
    String noteId, {
    String? title,
    String? transcript,
    String? notesMd,
  }) async {
    writes.add({
      'title': title,
      'transcript': transcript,
      'notes_md': notesMd,
    });
  }
}

Future<FakeNotesNotifier> pumpDetail(
  WidgetTester tester, {
  required NoteModel initial,
}) async {
  final fake = FakeNotesNotifier(initial);
  await tester.pumpWidget(ProviderScope(
    overrides: [notesProvider.overrideWith(() => fake)],
    child: const MaterialApp(home: NoteDetailScreen(noteId: 'n1')),
  ));
  await tester.pump();
  await tester.pump();
  return fake;
}

void main() {
  testWidgets('the primary action is a button, not the whole screen',
      (tester) async {
    // It used to live in Scaffold.bottomNavigationBar. ExamSaverButton centres
    // its content with no fixed height, which shrink-wraps under the unbounded
    // constraints of a ListView but EXPANDS under the bounded constraints the
    // bottom slot hands it — so the button swallowed the entire body and the
    // tabs, title and notes all disappeared behind it.
    await pumpDetail(
      tester,
      initial: note(
        status: 'ready',
        transcript: 'Something was said.',
        notesMd: '## Causes\n- Gallstones',
        notesStatus: 'ready',
      ),
    );

    final button = find.text('Make questions from this');
    expect(button, findsOneWidget);

    final height = tester.getSize(find.byType(ExamSaverButton)).height;
    expect(height, lessThan(120),
        reason: 'a button that tall is not a button, it is a wall');
  });

  testWidgets('a note opened while transcribing never saves an empty transcript',
      (tester) async {
    final fake = await pumpDetail(tester, initial: note());

    // The text lands a few seconds later, exactly as the poll delivers it.
    fake.emit(note(
      status: 'ready',
      transcript: 'The commonest cause is gallstones.',
      notesMd: '## Causes\n- Gallstones',
      notesStatus: 'ready',
    ));
    await tester.pump();

    // Editing the title is enough to trigger the autosave that did the damage.
    await tester.enterText(
        find.byType(TextField).first, 'Pancreatitis lecture');
    await tester.pump(const Duration(seconds: 2));

    expect(fake.writes, isNotEmpty, reason: 'the title edit should save');
    for (final write in fake.writes) {
      expect(write['transcript'], isNot(''),
          reason: 'an empty controller means "not loaded yet", never "the '
              'student cleared it"');
      expect(write['notes_md'], isNot(''));
    }
  });

  testWidgets('once the text has loaded, saves carry it rather than dropping it',
      (tester) async {
    // The complement of the test above, and the reason that one cannot simply
    // never send the field: a save has to include the real transcript and
    // notes, or editing the title would quietly strip them instead.
    final fake = await pumpDetail(
      tester,
      initial: note(
        status: 'ready',
        transcript: 'Give co amoxiclav.',
        notesMd: '## Management\n- Co-amoxiclav',
        notesStatus: 'ready',
      ),
    );

    await tester.enterText(
        find.byType(TextField).first, 'Pancreatitis lecture');
    await tester.pump(const Duration(seconds: 2));

    expect(fake.writes, isNotEmpty);
    final last = fake.writes.last;
    expect(last['title'], 'Pancreatitis lecture');
    expect(last['transcript'], 'Give co amoxiclav.',
        reason: 'a loaded transcript rides along untouched');
    expect(last['notes_md'], contains('Co-amoxiclav'));
  });

  testWidgets('says it is transcribing, not that the transcript is ready',
      (tester) async {
    await pumpDetail(tester, initial: note());

    expect(find.textContaining('Transcribing'), findsOneWidget);
    expect(
      find.textContaining('transcript is ready now'),
      findsNothing,
      reason: 'offering a transcript that does not exist sends the student to '
          'an empty tab',
    );
  });

  testWidgets('shows the written-up notes once they arrive', (tester) async {
    final fake = await pumpDetail(tester, initial: note());

    fake.emit(note(
      status: 'ready',
      transcript: 'The commonest cause is gallstones.',
      notesMd: '## Causes\n- Gallstones',
      notesStatus: 'ready',
    ));
    await tester.pump();

    // The waiting state gives way to the editable note — which is the whole
    // point of the screen, and what the student is waiting for.
    expect(find.textContaining('Transcribing'), findsNothing,
        reason: 'the wait is over once the write-up lands');
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget,
        reason: 'the notes are readable and there is a way into editing them');
  });
}
