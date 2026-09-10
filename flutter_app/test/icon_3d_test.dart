import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:examsaver/shared/widgets/icon_3d.dart';

/// Vertical offset the widget is currently applying to its asset.
double floatOffset(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find.ancestor(
      of: find.byType(Image),
      matching: find.byType(Transform),
    ),
  );
  return transform.transform.getTranslation().y;
}

Widget wrap(Widget child, {bool reduceMotion = false}) {
  return MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: child,
    ),
  );
}

void main() {
  testWidgets('floats the icon upward over time', (tester) async {
    await tester.pumpWidget(wrap(const Icon3D('notebook', size: 100)));

    // Rests un-offset, so the layout position is the icon's true position.
    expect(floatOffset(tester), 0);

    await tester.pump(const Duration(milliseconds: 1400)); // full up-swing
    final peak = floatOffset(tester);

    // Negative is upward, and amplitude is 5% of size.
    expect(peak, lessThan(0));
    expect(peak, closeTo(-5, 0.5));

    await tester.pump(const Duration(milliseconds: 1400)); // back down to rest
    expect(floatOffset(tester), closeTo(0, 0.5));
  });

  testWidgets('honours the platform reduce-motion setting', (tester) async {
    await tester.pumpWidget(
      wrap(const Icon3D('notebook', size: 100), reduceMotion: true),
    );

    await tester.pump(const Duration(milliseconds: 1400));
    expect(floatOffset(tester), 0);

    // A settled controller means pumpAndSettle terminates rather than timing
    // out, which is what a still-looping animation would do here.
    await tester.pumpAndSettle();
    expect(floatOffset(tester), 0);
  });

  testWidgets('animate: false renders the asset with no transform',
      (tester) async {
    await tester.pumpWidget(
      wrap(const Icon3D('notebook', size: 100, animate: false)),
    );

    expect(find.byType(Image), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byType(Image),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
  });

  testWidgets('is hidden from screen readers unless given a label',
      (tester) async {
    await tester.pumpWidget(wrap(const Icon3D('notebook')));
    expect(tester.widget<Image>(find.byType(Image)).semanticLabel, isNull);

    await tester.pumpWidget(
      wrap(const Icon3D('notebook', semanticLabel: 'No materials')),
    );
    expect(
      tester.widget<Image>(find.byType(Image)).semanticLabel,
      'No materials',
    );
  });
}
