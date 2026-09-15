/// What the Home "+" button offers, and where each choice goes.
///
/// The button used to do one thing — open the add-material screen — and now it
/// asks first, because recording is a second way in. Two things can regress
/// quietly here: an option disappearing, so a whole feature becomes
/// unreachable from the main screen; and a route drifting, so the button opens
/// the wrong thing or nothing at all. Neither would fail a compile.
library;

import 'package:examsaver/features/home/widgets/create_options_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// Records where the sheet navigated, using real routes rather than a mock so
/// a renamed path fails here instead of at runtime.
class Harness {
  final List<String> visited = [];

  GoRouter build() => GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) => Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showCreateOptionsSheet(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/record',
            builder: (context, state) {
              visited.add('/record');
              return const Scaffold(body: Text('recorder'));
            },
          ),
          GoRoute(
            path: '/materials/add',
            builder: (context, state) {
              visited.add('/materials/add');
              return const Scaffold(body: Text('add material'));
            },
          ),
        ],
      );
}

Future<Harness> openSheet(WidgetTester tester) async {
  final harness = Harness();
  await tester.pumpWidget(MaterialApp.router(routerConfig: harness.build()));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return harness;
}

void main() {
  testWidgets('offers both ways to start something', (tester) async {
    await openSheet(tester);

    expect(find.text('Record audio'), findsOneWidget,
        reason: 'the recorder must be reachable from the main screen');
    expect(find.text('Add material'), findsOneWidget,
        reason: 'uploading is still the thing the app is mainly for');
  });

  testWidgets('says what recording actually does', (tester) async {
    await openSheet(tester);

    // "Record audio" alone does not tell a student a transcript comes back,
    // which is the entire reason to press it.
    expect(
      find.textContaining('transcribe'),
      findsOneWidget,
      reason: 'the payoff belongs on the button, not two screens later',
    );
  });

  testWidgets('recording is offered first, because it has a deadline',
      (tester) async {
    await openSheet(tester);

    final record = tester.getTopLeft(find.text('Record audio'));
    final material = tester.getTopLeft(find.text('Add material'));

    expect(record.dy, lessThan(material.dy),
        reason: 'a lecture starts whether or not you found the button; '
            'a PDF will still be there this evening');
  });

  testWidgets('Record audio opens the recorder', (tester) async {
    final harness = await openSheet(tester);

    await tester.tap(find.text('Record audio'));
    await tester.pumpAndSettle();

    expect(harness.visited, contains('/record'));
  });

  testWidgets('Add material opens the upload screen', (tester) async {
    final harness = await openSheet(tester);

    await tester.tap(find.text('Add material'));
    await tester.pumpAndSettle();

    expect(harness.visited, contains('/materials/add'));
  });

  testWidgets('the sheet closes behind the choice', (tester) async {
    await openSheet(tester);

    await tester.tap(find.text('Record audio'));
    await tester.pumpAndSettle();

    // Left open, it would still be sitting there when the student comes back
    // from recording.
    expect(find.text('What are you adding?'), findsNothing,
        reason: 'the sheet should not outlive the choice made in it');
  });
}
