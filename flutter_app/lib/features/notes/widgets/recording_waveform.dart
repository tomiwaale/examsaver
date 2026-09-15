import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// A live level meter for the recorder.
///
/// It exists to answer one question the timer cannot: *is this thing actually
/// hearing anything?* A student who holds a phone the wrong way round for
/// forty minutes has lost the round, and a flat line is the only warning they
/// will get before it is too late.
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

class _RecordingWaveformState extends State<RecordingWaveform> {
  static const _barCount = 32;
  final List<double> _levels = List.filled(_barCount, 0);

  @override
  void didUpdateWidget(RecordingWaveform old) {
    super.didUpdateWidget(old);
    if (old.amplitude == widget.amplitude) return;
    setState(() {
      // Shift in place. `List.filled` is fixed-length by default, so the
      // obvious removeAt(0)/add() pair throws "Cannot remove from a
      // fixed-length list" on the very first amplitude tick — which is to say
      // the moment recording starts. Shifting also avoids reallocating the
      // buffer five times a second for the length of a lecture.
      for (var i = 0; i < _barCount - 1; i++) {
        _levels[i] = _levels[i + 1];
      }
      _levels[_barCount - 1] = widget.active ? widget.amplitude : 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (var i = 0; i < _barCount; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: math.max(4, _levels[i] * 60),
                  decoration: BoxDecoration(
                    color: widget.active
                        ? AppColors.primary.withValues(
                            alpha: 0.35 + (_levels[i] * 0.65))
                        : AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
