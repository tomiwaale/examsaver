import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:examsaver/features/practice/providers/study_set_provider.dart';
import 'package:examsaver/features/practice/widgets/generate_options_sheet.dart';

Widget host(Widget child) => ProviderScope(
      child: MaterialApp(home: Scaffold(body: child)),
    );

/// Pumps the sheet and returns whatever it pops.
Future<GenerateParams?> open(
  WidgetTester tester, {
  required StudySetType type,
  required bool hasExisting,
}) async {
  GenerateParams? result;
  await tester.pumpWidget(host(Builder(builder: (context) {
    return ElevatedButton(
      onPressed: () async {
        result = await showGenerateOptionsSheet(
          context: context,
          type: type,
          materialId: 'm1',
          materialTitle: 'Krebs Cycle',
          hasExisting: hasExisting,
        );
      },
      child: const Text('open'),
    );
  })));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('with no existing set, opens straight on the form',
      (tester) async {
    await open(tester, type: StudySetType.mcq, hasExisting: false);

    expect(find.text('How many?'), findsOneWidget);
    expect(find.text('Practice Now'), findsNothing);
    expect(find.text('Back'), findsNothing);
  });

  testWidgets('with an existing set, offers it before the form',
      (tester) async {
    await open(tester, type: StudySetType.mcq, hasExisting: true);

    expect(find.text('Practice Now'), findsOneWidget);
    // The form is behind the regenerate link, not shown alongside it.
    expect(find.text('How many?'), findsNothing);
  });

  testWidgets('flashcards offer both study modes rather than Practice Now',
      (tester) async {
    await open(tester, type: StudySetType.flashcard, hasExisting: true);

    expect(find.text('Review Due Cards'), findsOneWidget);
    expect(find.text('Study All Cards'), findsOneWidget);
    expect(find.text('Practice Now'), findsNothing);
  });

  testWidgets('practising an existing set returns cache-hitting params',
      (tester) async {
    GenerateParams? result;
    await tester.pumpWidget(host(Builder(builder: (context) {
      return ElevatedButton(
        onPressed: () async {
          result = await showGenerateOptionsSheet(
            context: context,
            type: StudySetType.flashcard,
            materialId: 'm1',
            materialTitle: 'Krebs Cycle',
            hasExisting: true,
          );
        },
        child: const Text('open'),
      );
    })));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Review Due Cards'));
    await tester.pumpAndSettle();

    // These three fields together are what study_set_provider reads as
    // "serve the cached set" — if any of them drifts, practising an existing
    // set silently starts costing an AI call.
    expect(result!.difficulty, 'basic');
    expect(result!.usmleMode, false);
    expect(result!.count, isNull);

    expect(result!.materialTitle, 'Krebs Cycle');
    expect(result!.flashcardMode, FlashcardStudyMode.dueOnly);
  });

  testWidgets('Study All Cards carries the allCards mode', (tester) async {
    GenerateParams? result;
    await tester.pumpWidget(host(Builder(builder: (context) {
      return ElevatedButton(
        onPressed: () async {
          result = await showGenerateOptionsSheet(
            context: context,
            type: StudySetType.flashcard,
            materialId: 'm1',
            hasExisting: true,
          );
        },
        child: const Text('open'),
      );
    })));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Study All Cards'));
    await tester.pumpAndSettle();

    expect(result!.flashcardMode, FlashcardStudyMode.allCards);
  });

  testWidgets('the regenerate link reveals the form, and Back returns',
      (tester) async {
    await open(tester, type: StudySetType.mcq, hasExisting: true);

    await tester.tap(find.text('Generate new MCQs'));
    await tester.pumpAndSettle();
    expect(find.text('How many?'), findsOneWidget);
    expect(find.text('Practice Now'), findsNothing);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Practice Now'), findsOneWidget);
    expect(find.text('How many?'), findsNothing);
  });

  testWidgets('route segments match the practice routes', (tester) async {
    expect(StudySetType.mcq.routeSegment, 'mcq');
    expect(StudySetType.flashcard.routeSegment, 'flashcards');
    expect(StudySetType.fillBlank.routeSegment, 'fill-blank');
    expect(StudySetType.summary.routeSegment, 'summary');
  });
}
