import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:examsaver/core/router/app_router.dart';
import 'package:examsaver/core/services/onboarding_service.dart';
import 'package:examsaver/features/auth/screens/first_run_screen.dart';
import 'package:examsaver/features/auth/screens/onboarding_subject_screen.dart';

/// Onboarding used to be a dead end for anyone whose course wasn't one of the
/// 29 built-in chips: search only filtered the list, Continue stayed disabled,
/// and whatever they did pick was thrown away. These pin the fix — a typed-in
/// course is accepted, and the answers survive to seed the first quiz.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpSubjects(WidgetTester tester) async {
    final router = GoRouter(
      initialLocation: AppRoutes.onboardingSubject,
      routes: [
        GoRoute(
          path: AppRoutes.onboardingSubject,
          builder: (_, __) => const OnboardingSubjectScreen(),
        ),
        GoRoute(
          path: AppRoutes.register,
          builder: (_, __) => const Scaffold(body: Text('register')),
        ),
        GoRoute(
          path: AppRoutes.onboardingGoal,
          builder: (_, __) => const Scaffold(body: Text('goal')),
        ),
        GoRoute(
          path: AppRoutes.login,
          builder: (_, __) => const Scaffold(body: Text('login')),
        ),
      ],
    );
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  group('subject screen', () {
    testWidgets('a course that is not in the list can be added and carried on',
        (tester) async {
      await pumpSubjects(tester);

      await tester.enterText(find.byType(TextField), 'Nutrition');
      await tester.pump();
      expect(find.text('Add "Nutrition"'), findsOneWidget);

      await tester.tap(find.text('Add "Nutrition"'));
      await tester.pumpAndSettle();
      expect(find.text('Nutrition'), findsOneWidget,
          reason: 'the new subject shows as a selected chip');

      await tester.tap(find.text('Continue →'));
      await tester.pumpAndSettle();

      expect(find.text('register'), findsOneWidget);
      expect(await OnboardingService.subjects(), ['Nutrition']);
    });

    testWidgets('an exact match is not offered twice', (tester) async {
      await pumpSubjects(tester);

      await tester.enterText(find.byType(TextField), 'anatomy');
      await tester.pump();
      expect(find.textContaining('Add "'), findsNothing);
      expect(find.text('Anatomy'), findsOneWidget);
    });

    testWidgets('picks survive going back and returning', (tester) async {
      SharedPreferences.setMockInitialValues({
        'onboarding_subjects': ['Anatomy', 'Food Science'],
      });
      await pumpSubjects(tester);

      expect(find.text('Food Science'), findsOneWidget,
          reason: 'a typed-in subject is restored as its own chip');

      await tester.tap(find.text('Continue →'));
      await tester.pumpAndSettle();
      expect(await OnboardingService.subjects(),
          unorderedEquals(['Anatomy', 'Food Science']));
    });
  });

  group('first-quiz topic ideas', () {
    test('built-in subjects map to a specific starter topic', () {
      expect(topicIdeasFor(['Biochemistry']), ['Glycolysis']);
    });

    test('a typed-in subject is quizzed on as itself', () {
      expect(topicIdeasFor(['Nutrition']), ['Nutrition']);
    });

    test('at most four, without duplicates', () {
      // Biology and Physics share starter topics with other subjects.
      expect(
        topicIdeasFor([
          'Biology',
          'Physics',
          'Anatomy',
          'Nutrition',
          'Surgery',
          'Statistics',
        ]),
        [
          'Cell division',
          "Newton's laws of motion",
          'Brachial plexus',
          'Nutrition'
        ],
      );
    });

    test('no subjects gives nothing, so the screen keeps its defaults', () {
      expect(topicIdeasFor(const []), isEmpty);
    });
  });
}
