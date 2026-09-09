/// Shared page transitions for [GoRoute.pageBuilder].
///
/// Three patterns, picked by how the incoming route relates to the one it
/// replaces — the transition is what tells the user which kind of move just
/// happened, so a screen should keep the same one everywhere it is reachable:
///
///  * [fadeThrough] — lateral moves with no "deeper": the five bottom-nav tabs
///    and the splash/auth/onboarding chain. Nothing slides, because there is
///    no forward direction to imply.
///  * [slideForward] — one level deeper (material detail, settings, saved
///    quizzes). Enters from the trailing edge and pushes the old page slightly
///    the other way, so going back reads as the mirror of going forward.
///  * [heroFade] — destinations reached through a Hero flight. The page only
///    fades, so the flying element is the one thing moving; a page that slides
///    in while a hero flies across it reads as two unrelated animations.
///  * [slideUp] — full-screen surfaces that take over the app: quiz sessions,
///    live challenges, competitions. Reads as "on top of", not "after".
///
/// Durations stay short (≤260ms) on purpose. These also run on Flutter web,
/// where anything longer feels sluggish rather than smooth.
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

const Duration _kFast = Duration(milliseconds: 220);
const Duration _kBack = Duration(milliseconds: 180);

/// Wraps [builder] with the two things every transition here needs: a stable
/// page key, and an escape hatch for users who have asked the OS to reduce
/// motion (where we hand back the child unanimated rather than a faster
/// animation — the request is for no movement, not less of it).
CustomTransitionPage<T> _page<T>(
  GoRouterState state,
  Widget child,
  RouteTransitionsBuilder builder, {
  Duration duration = _kFast,
  Duration reverseDuration = _kBack,
}) {
  return CustomTransitionPage<T>(
    key: state.pageKey,
    child: child,
    transitionDuration: duration,
    reverseTransitionDuration: reverseDuration,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      return builder(context, animation, secondaryAnimation, child);
    },
  );
}

/// Crossfade with a whisper of scale. For tab switches and auth steps.
CustomTransitionPage<T> fadeThrough<T>(GoRouterState state, Widget child) {
  return _page<T>(state, child, (context, animation, _, child) {
    return FadeTransition(
      // Hold briefly before fading in so the outgoing page has cleared out;
      // overlapping both fades at full strength muddies the middle of the
      // transition into a wash of both screens at once.
      opacity: CurvedAnimation(
        parent: animation,
        curve: const Interval(0.25, 1, curve: Curves.easeOut),
      ),
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.98, end: 1).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    );
  });
}

/// Slide in from the trailing edge, nudging the outgoing page the other way.
/// For pushing one level deeper.
CustomTransitionPage<T> slideForward<T>(GoRouterState state, Widget child) {
  return _page<T>(state, child,
      (context, animation, secondaryAnimation, child) {
    return SlideTransition(
      // secondaryAnimation drives this page while it is being covered by the
      // next one, which is what produces the parallax on the way deeper.
      position: Tween<Offset>(begin: Offset.zero, end: const Offset(-0.2, 0))
          .animate(CurvedAnimation(
        parent: secondaryAnimation,
        curve: Curves.easeOutCubic,
      )),
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0.25, 0), end: Offset.zero)
            .animate(CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        )),
        child: FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    );
  });
}

/// Rise from the bottom edge. For full-screen surfaces that take over the app.
CustomTransitionPage<T> slideUp<T>(GoRouterState state, Widget child) {
  return _page<T>(
    state,
    child,
    (context, animation, _, child) {
      return SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 0.06), end: Offset.zero)
            .animate(CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        )),
        child: FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      );
    },
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 200),
  );
}

/// Plain fade, for pages whose entrance is carried by a [Hero] flight.
CustomTransitionPage<T> heroFade<T>(GoRouterState state, Widget child) {
  return _page<T>(
    state,
    child,
    (context, animation, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    ),
    // Matches Hero's own default flight duration so the page finishes settling
    // at the same moment the tile finishes growing.
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 240),
  );
}
