/// The level meter, which answers the one question the timer cannot: is this
/// thing actually hearing anything?
///
/// It shipped broken. `List.filled` is fixed-length by default, so the
/// removeAt(0)/add() pair it used threw "Cannot remove from a fixed-length
/// list" on the first amplitude tick — a red screen the instant recording
/// started, and a flat meter behind it. Nothing caught it because no test ever
/// changed the amplitude.
library;

import 'package:examsaver/features/notes/widgets/recording_waveform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpAmplitude(WidgetTester tester, double a, {bool active = true}) {
  return tester.pumpWidget(MaterialApp(
    home: Scaffold(body: RecordingWaveform(amplitude: a, active: active)),
  ));
}

void main() {
  testWidgets('survives a changing amplitude', (tester) async {
    await pumpAmplitude(tester, 0.0);

    // Five seconds of ticks at the recorder's 200ms interval.
    for (var i = 0; i < 25; i++) {
      await pumpAmplitude(tester, (i % 10) / 10);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull,
          reason: 'tick $i threw — the meter must outlast a whole lecture');
    }
  });

  testWidgets('keeps a fixed number of bars as levels shift through',
      (tester) async {
    await pumpAmplitude(tester, 0.2);
    final before = find.byType(AnimatedContainer).evaluate().length;

    for (var i = 0; i < 10; i++) {
      await pumpAmplitude(tester, i / 10);
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.byType(AnimatedContainer).evaluate().length, before,
        reason: 'the buffer shifts, it does not grow');
  });

  testWidgets('going inactive does not throw', (tester) async {
    await pumpAmplitude(tester, 0.8);
    await pumpAmplitude(tester, 0.0, active: false);
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
  });
}
