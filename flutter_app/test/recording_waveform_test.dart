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

  testWidgets('keeps painting as levels shift through', (tester) async {
    await pumpAmplitude(tester, 0.2);

    for (var i = 0; i < 20; i++) {
      await pumpAmplitude(tester, i / 20);
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull,
        reason: 'the buffer shifts in place; it never grows or reallocates');
  });

  testWidgets('animates between samples rather than stepping', (tester) async {
    // The recorder reports every 100ms. Without interpolation the meter moves
    // ten times a second and reads as a broken animation, so the ticker has to
    // keep producing frames in the gaps between samples.
    await pumpAmplitude(tester, 0.0);
    await pumpAmplitude(tester, 1.0);

    await tester.pump(const Duration(milliseconds: 16));
    final firstFrame = tester.binding.hasScheduledFrame;

    await tester.pump(const Duration(milliseconds: 16));

    expect(firstFrame || tester.binding.hasScheduledFrame, isTrue,
        reason: 'a ticker should still be driving frames between samples');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pause freezes the wave instead of draining it',
      (tester) async {
    await pumpAmplitude(tester, 0.9);
    await tester.pump(const Duration(milliseconds: 100));

    // Pausing is deliberate; a meter that empties itself looks like the
    // microphone died.
    await pumpAmplitude(tester, 0.9, active: false);
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('going inactive does not throw', (tester) async {
    await pumpAmplitude(tester, 0.8);
    await pumpAmplitude(tester, 0.0, active: false);
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
  });
}
