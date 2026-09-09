import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

/// Routes incoming App Links / Universal Links into the app's router.
///
/// Only referral invites (`https://examsaverapp.com/join/<CODE>`) are claimed
/// today; anything else is ignored rather than blindly pushed, so a stray link
/// can't navigate the app somewhere arbitrary.
///
/// Web needs none of this — the browser URL is already the route, and go_router
/// parses /join/:code straight from it — so init() is a no-op there.
class DeepLinkService {
  DeepLinkService._();

  static AppLinks? _appLinks;
  static StreamSubscription<Uri>? _sub;

  /// [onRoute] receives an in-app path to navigate to.
  static Future<void> init(void Function(String route) onRoute) async {
    if (kIsWeb) return;

    try {
      final links = _appLinks ??= AppLinks();

      // The link that cold-started the app. getInitialLink() returns null on a
      // normal launch.
      final initial = await links.getInitialLink();
      if (initial != null) _handle(initial, onRoute);

      // Links that arrive while the app is already running.
      await _sub?.cancel();
      _sub = links.uriLinkStream.listen(
        (uri) => _handle(uri, onRoute),
        onError: (Object e) => debugPrint('[DeepLink] stream error: $e'),
      );
    } catch (e) {
      // A missing platform channel must not take down app startup — deep links
      // are an enhancement, and the code can still be typed by hand.
      debugPrint('[DeepLink] init failed: $e');
    }
  }

  static void _handle(Uri uri, void Function(String route) onRoute) {
    final segments = uri.pathSegments;
    if (segments.length >= 2 && segments.first == 'join') {
      final code = segments[1].trim();
      if (code.isNotEmpty) {
        debugPrint('[DeepLink] referral invite: $code');
        // The router's redirect stashes the code and forwards to register (or
        // to the referrals screen for someone already signed in).
        onRoute('/join/$code');
      }
    }
  }

  static Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }
}
