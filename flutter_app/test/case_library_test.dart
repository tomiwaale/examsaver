// Does the clinical case UI actually work, or does it merely compile?
//
// `flutter analyze` proves the types line up. It does not prove the card is in
// the tree, that the step chips filter anything, or that tapping a case goes
// anywhere. These pump the real widgets and press the real buttons.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:examsaver/core/router/app_router.dart';
import 'package:examsaver/features/billing/models/subscription_model.dart';
import 'package:examsaver/features/billing/providers/subscription_provider.dart';
import 'package:examsaver/features/case_scenario/models/case_models.dart';
import 'package:examsaver/features/case_scenario/providers/case_provider.dart';
import 'package:examsaver/features/case_scenario/screens/case_library_screen.dart';

const _surgery = CaseSummary(
  id: 'case-surg',
  slug: 'acute-appendicitis-01',
  title: 'Right iliac fossa pain in a 22-year-old student',
  department: 'surgery',
  examTarget: 'mbbs_finals',
  difficulty: 'standard',
  rubricItems: 91,
);

const _medicine = CaseSummary(
  id: 'case-med',
  slug: 'sickle-cell-crisis-01',
  title: 'Bone pain in a 19-year-old with sickle cell disease',
  department: 'medicine',
  examTarget: 'mbbs_finals',
  difficulty: 'standard',
  rubricItems: 77,
);

/// The library plus somewhere for it to navigate TO, so a tap can be observed
/// rather than assumed.
Future<GoRouter> _pumpLibrary(
  WidgetTester tester, {
  required List<CaseSummary> cases,
  PlanLimits? limits,
  UsageStats? usage,
}) async {
  final router = GoRouter(
    initialLocation: AppRoutes.caseLibrary,
    routes: [
      GoRoute(
        path: AppRoutes.caseLibrary,
        builder: (_, __) => const CaseLibraryScreen(),
      ),
      GoRoute(
        path: AppRoutes.caseBrief,
        builder: (_, __) => const Scaffold(body: Text('BRIEF REACHED')),
      ),
    ],
  );

  await tester.pumpWidget(ProviderScope(
    overrides: [
      caseLibraryProvider.overrideWith((ref) async => cases),
      planLimitsProvider.overrideWithValue(
          limits ?? PlanLimits.free.copyWithCases(12)),
      usageProvider.overrideWithValue(usage ?? const UsageStats()),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return router;
}

extension on PlanLimits {
  /// Tiny helper so the tests read as intent rather than as a 20-field literal.
  PlanLimits copyWithCases(int cases) => PlanLimits(
        uploadsPerMonth: uploadsPerMonth,
        maxFileSizeMb: maxFileSizeMb,
        mcqPerDoc: mcqPerDoc,
        flashcardPerDoc: flashcardPerDoc,
        fillBlankPerDoc: fillBlankPerDoc,
        chatMessagesPerDay: chatMessagesPerDay,
        canSetDifficulty: canSetDifficulty,
        canUsmleMode: canUsmleMode,
        canYoutubeImport: canYoutubeImport,
        canExport: canExport,
        canSendSharedSets: canSendSharedSets,
        streakFreezesPerMonth: streakFreezesPerMonth,
        streakRestoresPerMonth: streakRestoresPerMonth,
        hasAnalytics: hasAnalytics,
        hasOfflineMode: hasOfflineMode,
        hasExamSimulation: hasExamSimulation,
        clinicalCasesPerMonth: cases,
      );
}

void main() {
  group('the library renders what the server returned', () {
    testWidgets('shows every case', (tester) async {
      await _pumpLibrary(tester, cases: const [_surgery, _medicine]);
      expect(find.textContaining('Right iliac fossa pain'), findsOneWidget);
      expect(find.textContaining('Bone pain in a 19-year-old'), findsOneWidget);
    });

    testWidgets('shows the three steps', (tester) async {
      await _pumpLibrary(tester, cases: const [_surgery, _medicine]);
      expect(find.textContaining('STEP 1'), findsOneWidget);
      expect(find.textContaining('STEP 2'), findsOneWidget);
      expect(find.textContaining('STEP 3'), findsOneWidget);
    });

    testWidgets('counts come from the whole library, not the filtered set',
        (tester) async {
      // A step must never hide how much sits behind the option not picked.
      await _pumpLibrary(tester, cases: const [_surgery, _medicine]);
      expect(find.text('Surgery · 1'), findsOneWidget);
      expect(find.text('Medicine · 1'), findsOneWidget);
    });

    testWidgets('an empty library says review is pending, not that it broke',
        (tester) async {
      await _pumpLibrary(tester, cases: const []);
      expect(find.text('No cases yet'), findsOneWidget);
      expect(find.textContaining('reviewed by a doctor'), findsOneWidget);
    });
  });

  group('the steps actually narrow', () {
    testWidgets('picking a department hides the other one', (tester) async {
      await _pumpLibrary(tester, cases: const [_surgery, _medicine]);
      expect(find.textContaining('Bone pain'), findsOneWidget);

      await tester.tap(find.text('Surgery · 1'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Right iliac fossa pain'), findsOneWidget);
      expect(find.textContaining('Bone pain'), findsNothing);
      expect(find.textContaining('1 CASE MATCHES'), findsOneWidget);
    });

    testWidgets('tapping the same chip again widens it back', (tester) async {
      await _pumpLibrary(tester, cases: const [_surgery, _medicine]);
      await tester.tap(find.text('Surgery · 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Surgery · 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bone pain'), findsOneWidget);
    });
  });

  group('tapping a case goes somewhere', () {
    testWidgets('navigates to that case\'s brief', (tester) async {
      await _pumpLibrary(tester, cases: const [_surgery]);
      await tester.tap(find.textContaining('Right iliac fossa pain'));
      await tester.pumpAndSettle();

      // Arriving at the brief screen is the proof. Asserting on
      // currentConfiguration.uri would test GoRouter's bookkeeping instead:
      // it reports the base route for an imperative push.
      expect(find.text('BRIEF REACHED'), findsOneWidget);
      expect(find.byType(CaseLibraryScreen), findsNothing);
    });
  });

  group('the quota is visible before a case is chosen', () {
    testWidgets('shows what is left', (tester) async {
      await _pumpLibrary(tester,
          cases: const [_surgery],
          usage: const UsageStats(clinicalCasesUsed: 3));
      expect(find.text('9 of 12 left'), findsOneWidget);
    });

    testWidgets('says so plainly at zero', (tester) async {
      await _pumpLibrary(tester,
          cases: const [_surgery],
          usage: const UsageStats(clinicalCasesUsed: 12));
      expect(find.text('None left'), findsOneWidget);
    });
  });
}
