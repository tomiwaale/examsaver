import 'package:examsaver/features/notes/screens/record_note_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the record screen builds at all', (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: RecordNoteScreen()),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
