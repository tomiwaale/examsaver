/// The formatting buttons above the keyboard, and what they do to the text.
///
/// The notes are Markdown, and on a phone nobody types `**` around a drug name
/// by hand — so without these buttons the structure the model produced decays
/// the moment a student starts editing. Each one has to behave the way a
/// formatting button does anywhere else: act on a selection, toggle off when
/// pressed twice, and never eat the caret.
library;

import 'package:examsaver/features/notes/widgets/markdown_toolbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<TextEditingController> pumpToolbar(
  WidgetTester tester, {
  required String text,
  required TextSelection selection,
}) async {
  final controller = TextEditingController.fromValue(
    TextEditingValue(text: text, selection: selection),
  );
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: MarkdownToolbar(controller: controller)),
  ));
  return controller;
}

/// Taps a button by the tooltip it carries, which is also what a screen reader
/// announces — so this fails if the button stops being identifiable.
Future<void> tapButton(WidgetTester tester, String tooltip) async {
  await tester.tap(find.byTooltip(tooltip));
  await tester.pump();
}

void main() {
  group('bold', () {
    testWidgets('wraps the selected words', (tester) async {
      final c = await pumpToolbar(
        tester,
        text: 'Give co-amoxiclav now',
        selection: const TextSelection(baseOffset: 5, extentOffset: 17),
      );

      await tapButton(tester, 'Bold');

      expect(c.text, 'Give **co-amoxiclav** now');
    });

    testWidgets('leaves an empty pair to type into when nothing is selected',
        (tester) async {
      final c = await pumpToolbar(
        tester,
        text: 'Dose: ',
        selection: const TextSelection.collapsed(offset: 6),
      );

      await tapButton(tester, 'Bold');

      expect(c.text, 'Dose: ****');
      expect(c.selection.baseOffset, 8,
          reason: 'the caret belongs between the markers, ready to type');
    });
  });

  group('bullets and headings', () {
    testWidgets('prefixes the line the caret is on', (tester) async {
      final c = await pumpToolbar(
        tester,
        text: 'Causes\nGallstones',
        selection: const TextSelection.collapsed(offset: 12),
      );

      await tapButton(tester, 'Bullet');

      expect(c.text, 'Causes\n- Gallstones',
          reason: 'only the current line changes, not the whole note');
    });

    testWidgets('pressing the same button again takes the prefix off',
        (tester) async {
      final c = await pumpToolbar(
        tester,
        text: '- Gallstones',
        selection: const TextSelection.collapsed(offset: 5),
      );

      await tapButton(tester, 'Bullet');

      expect(c.text, 'Gallstones',
          reason: 'a formatting button that only ever adds is a trap');
    });

    testWidgets('swaps one marker for another rather than stacking them',
        (tester) async {
      final c = await pumpToolbar(
        tester,
        text: '- Investigations',
        selection: const TextSelection.collapsed(offset: 6),
      );

      await tapButton(tester, 'Heading');

      expect(c.text, '## Investigations',
          reason: 'stacking would give "- ## Investigations", which renders '
              'as neither');
    });

    testWidgets('heading applies to the first line without a leading newline',
        (tester) async {
      final c = await pumpToolbar(
        tester,
        text: 'Acute pancreatitis',
        selection: const TextSelection.collapsed(offset: 0),
      );

      await tapButton(tester, 'Heading');

      expect(c.text, '## Acute pancreatitis');
    });

    testWidgets('the caret keeps its place in the text after a prefix',
        (tester) async {
      final c = await pumpToolbar(
        tester,
        text: 'Gallstones',
        selection: const TextSelection.collapsed(offset: 4),
      );

      await tapButton(tester, 'Bullet');

      expect(c.selection.baseOffset, 6,
          reason: 'the caret should sit at the same word, not jump to 0');
    });
  });

  group('marking something unclear', () {
    testWidgets('inserts a marker the rewrite prompt also knows about',
        (tester) async {
      // The write-up prompt is told to emit [unclear] rather than guess at a
      // garbled word; a student marking one by hand should match.
      final c = await pumpToolbar(
        tester,
        text: 'Give 5 mg of ',
        selection: const TextSelection.collapsed(offset: 13),
      );

      await tapButton(tester, 'Mark unclear');

      expect(c.text, 'Give 5 mg of [unclear]');
    });

    testWidgets('replaces the selection rather than appending to it',
        (tester) async {
      final c = await pumpToolbar(
        tester,
        text: 'Give documentin now',
        selection: const TextSelection(baseOffset: 5, extentOffset: 15),
      );

      await tapButton(tester, 'Mark unclear');

      expect(c.text, 'Give [unclear] now');
    });
  });
}
