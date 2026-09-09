/// Numbers that count up to their value instead of snapping to it.
///
/// Both widgets lean on [TweenAnimationBuilder]'s re-targeting: `begin` applies
/// only on the first build, and any later change to `value` animates from
/// wherever the number currently is. So the same widget gives you a count-up on
/// first paint *and* a smooth roll when a provider pushes a new figure — no
/// controller, no ticker, nothing to dispose.
///
/// Unlike the page transitions in `core/router/page_transitions.dart`, these are
/// deliberately slow (~900ms). A transition blocks the user getting where they
/// are going, so it must be brief; a counter is the thing the user came to look
/// at, and counting too fast to read defeats the point of counting at all.
library;

import 'package:flutter/material.dart';

const Duration _kCount = Duration(milliseconds: 900);

/// Drives a double from 0 to [value] and rebuilds [builder] with each step.
/// Use when one animated figure feeds several widgets at once — a ring and the
/// label inside it, say — so they cannot drift out of sync.
class AnimatedValue extends StatelessWidget {
  final double value;
  final Duration duration;
  final Curve curve;
  final Widget Function(BuildContext context, double value) builder;

  const AnimatedValue({
    super.key,
    required this.value,
    required this.builder,
    this.duration = _kCount,
    this.curve = Curves.easeOutCubic,
  });

  @override
  Widget build(BuildContext context) {
    // Reduced motion means land on the answer, not race to it.
    if (MediaQuery.disableAnimationsOf(context)) return builder(context, value);

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: value),
      duration: duration,
      curve: curve,
      builder: (context, v, _) => builder(context, v),
    );
  }
}

/// A single number that counts up.
///
/// [format] turns the in-flight double into display text, so a tile showing
/// "84%" or "1.2K" animates as one number rather than needing the caller to
/// pre-render a string it can no longer interpolate.
class AnimatedCount extends StatelessWidget {
  final num value;
  final String Function(num value) format;
  final TextStyle? style;
  final Duration duration;
  final Curve curve;

  const AnimatedCount({
    super.key,
    required this.value,
    this.format = _defaultFormat,
    this.style,
    this.duration = _kCount,
    this.curve = Curves.easeOutCubic,
  });

  static String _defaultFormat(num value) => '${value.round()}';

  @override
  Widget build(BuildContext context) {
    return AnimatedValue(
      value: value.toDouble(),
      duration: duration,
      curve: curve,
      builder: (context, v) => Text(format(v), style: style),
    );
  }
}
