/// Entrance animations for list items — fade up, offset per position, so a
/// list assembles itself instead of appearing all at once.
///
/// The hard part of a staggered list is not the stagger, it is *not* staggering
/// at the wrong moment. A lazy [ListView.builder] or [SliverChildBuilderDelegate]
/// builds items as they scroll into view, so a naive `index * 50ms` delay means
/// row 20 sits invisible for a second after you scroll to it — the animation
/// that looked good on arrival turns into blank rows chasing the scroll.
///
/// [EntranceScope] fixes that by stamping the moment a list first rendered.
/// Items built inside a short window after that stamp animate; anything built
/// later — because the user scrolled — appears instantly, which is what a list
/// is supposed to do once you are already reading it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// How long after a list first renders entrance animations still apply.
/// Comfortably past the last staggered item (cap × step + duration).
const Duration _kEntranceWindow = Duration(milliseconds: 900);

const Duration _kStep = Duration(milliseconds: 50);
const int _kMaxStaggerIndex = 8;

class _EntranceEpoch extends InheritedWidget {
  final DateTime start;
  const _EntranceEpoch({required this.start, required super.child});

  @override
  bool updateShouldNotify(_EntranceEpoch oldWidget) => oldWidget.start != start;
}

/// Stamps when its subtree first appeared, so descendant [FadeSlideIn]s can
/// tell "the list just arrived" from "the user scrolled down".
///
/// Place it around the *resolved* list, inside the `data:` branch of whatever
/// async builder feeds it — not around the whole screen. Wrapping the screen
/// stamps the moment the spinner appeared, so by the time rows arrive the
/// window has already closed and nothing animates.
///
/// Being a proxy widget it adds no render object, so it is equally valid in a
/// sliver slot as in a box one.
class EntranceScope extends StatefulWidget {
  final Widget child;
  const EntranceScope({super.key, required this.child});

  @override
  State<EntranceScope> createState() => _EntranceScopeState();
}

class _EntranceScopeState extends State<EntranceScope> {
  final DateTime _start = DateTime.now();

  @override
  Widget build(BuildContext context) =>
      _EntranceEpoch(start: _start, child: widget.child);
}

/// Fades [child] in while it rises by [offsetY] logical pixels.
class FadeSlideIn extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offsetY;

  const FadeSlideIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 320),
    this.offsetY = 12,
  });

  /// Entrance for row [index] of a list.
  ///
  /// The delay stops climbing after [_kMaxStaggerIndex] so a long list does not
  /// make its lower rows wait seconds; past that point every remaining row
  /// shares the last slot and they come in together.
  factory FadeSlideIn.listItem({
    Key? key,
    required int index,
    required Widget child,
    double offsetY = 12,
  }) {
    return FadeSlideIn(
      key: key,
      delay: _kStep * math.min(index, _kMaxStaggerIndex),
      offsetY: offsetY,
      child: child,
    );
  }

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  Timer? _timer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs once per element, not per rebuild — a Riverpod-driven list rebuilds
    // constantly and must not replay its entrance every time.
    if (_started) return;
    _started = true;

    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }

    final scope = context.getInheritedWidgetOfExactType<_EntranceEpoch>();
    if (scope != null &&
        DateTime.now().difference(scope.start) > _kEntranceWindow) {
      // Built well after the list arrived, so this is a scroll, not an
      // entrance. Show it immediately.
      _controller.value = 1;
      return;
    }

    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      _timer = Timer(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: AnimatedBuilder(
        animation: curved,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, widget.offsetY * (1 - curved.value)),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}
