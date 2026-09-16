import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// A live level meter for the recorder.
///
/// It exists to answer the one question the timer cannot: *is this thing
/// actually hearing anything?* A student who pockets a phone face-down for
/// forty minutes has lost the round, and a flat wave is the only warning they
/// will get while there is still time to fix it.
///
/// Two things make it read as sound rather than as a progress bar. It is
/// mirrored about the centre, which is the shape everyone recognises from
/// every voice recorder they have used; and it is interpolated on a ticker, so
/// it moves at display rate rather than stepping whenever a new sample lands.
/// The recorder only reports amplitude every 100ms, and unsmoothed that looks
/// like a broken animation rather than a quiet room.
class RecordingWaveform extends StatefulWidget {
  final double amplitude;
  final bool active;

  const RecordingWaveform({
    super.key,
    required this.amplitude,
    this.active = true,
  });

  @override
  State<RecordingWaveform> createState() => _RecordingWaveformState();
}

class _RecordingWaveformState extends State<RecordingWaveform>
    with SingleTickerProviderStateMixin {
  static const _barCount = 46;

  /// Where each bar is heading, updated when a sample arrives.
  final List<double> _targets = List.filled(_barCount, 0);

  /// Where each bar is now, walked toward [_targets] every frame.
  final List<double> _current = List.filled(_barCount, 0);

  late final AnimationController _ticker;

  /// Repaint signal. Bumping this avoids a setState on every frame — the
  /// painter is the only thing that needs to know.
  final ValueNotifier<int> _frame = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )
      ..addListener(_advance)
      ..repeat();
  }

  @override
  void dispose() {
    _ticker
      ..removeListener(_advance)
      ..dispose();
    _frame.dispose();
    super.dispose();
  }

  void _advance() {
    var moved = false;
    for (var i = 0; i < _barCount; i++) {
      final delta = _targets[i] - _current[i];
      if (delta.abs() < 0.002) {
        _current[i] = _targets[i];
        continue;
      }
      // Rising fast and falling slow is what makes a meter feel responsive:
      // a syllable should spike immediately and decay, not average away.
      _current[i] += delta * (delta > 0 ? 0.55 : 0.18);
      moved = true;
    }
    if (moved) _frame.value++;
  }

  @override
  void didUpdateWidget(RecordingWaveform old) {
    super.didUpdateWidget(old);
    if (old.amplitude == widget.amplitude && old.active == widget.active) {
      return;
    }

    // Paused freezes the wave where it stands rather than draining it to
    // nothing — a drained meter looks like a dead microphone, and pausing is
    // something the student did on purpose.
    if (!widget.active) {
      _frame.value++;
      return;
    }

    // Shift in place. `List.filled` is fixed-length by default, so the obvious
    // removeAt(0)/add() pair throws on the first tick — which is to say the
    // moment recording starts.
    for (var i = 0; i < _barCount - 1; i++) {
      _targets[i] = _targets[i + 1];
    }
    _targets[_barCount - 1] = widget.amplitude.clamp(0.0, 1.0);
    _frame.value++;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 96,
      width: double.infinity,
      child: CustomPaint(
        painter: _WavePainter(
          levels: _current,
          active: widget.active,
          repaint: _frame,
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  final List<double> levels;
  final bool active;

  _WavePainter({
    required this.levels,
    required this.active,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final count = levels.length;
    if (count == 0) return;

    final slot = size.width / count;
    final barWidth = math.min(4.0, slot * 0.55);
    final centreY = size.height / 2;
    final maxHalf = (size.height / 2) - 4;

    // A resting line, so silence reads as "listening and hearing nothing"
    // rather than as a component that failed to load.
    final restPaint = Paint()
      ..color = AppColors.border
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(slot / 2, centreY),
      Offset(size.width - slot / 2, centreY),
      restPaint,
    );

    for (var i = 0; i < count; i++) {
      final level = levels[i].clamp(0.0, 1.0);
      if (level <= 0.001) continue;

      // Newer samples sit to the right and are drawn strongest, so the eye
      // follows the live edge instead of the whole band at once.
      final recency = 0.35 + (i / (count - 1)) * 0.65;
      final half = math.max(1.5, level * maxHalf);
      final x = (slot * i) + (slot / 2);

      final paint = Paint()
        ..color = (active ? AppColors.primary : AppColors.textMuted)
            .withValues(alpha: active ? recency : recency * 0.45)
        ..strokeWidth = barWidth
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(
        Offset(x, centreY - half),
        Offset(x, centreY + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.active != active;
}
