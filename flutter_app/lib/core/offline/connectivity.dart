/// Whether the device currently has a usable connection.
///
/// `connectivity_plus` reports the *transport* — "this phone is on Wi-Fi" —
/// which is not the same claim as "the server is reachable": a campus portal or
/// a dead hotspot both look connected. So the signal here is deliberately
/// asymmetric. Losing the transport is trusted immediately, because it is never
/// a false negative; regaining it only marks us hopeful, and the first real
/// request decides. [reportReachable] and [reportUnreachable] let those requests
/// feed what they learned back in.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ConnectivityService {
  ConnectivityService._();

  static final _connectivity = Connectivity();
  static StreamSubscription<List<ConnectivityResult>>? _sub;

  /// The app's current belief about reachability. Starts optimistic: a user who
  /// opens the app online should never see an offline banner flash first.
  static final ValueNotifier<bool> isOnline = ValueNotifier(true);

  /// Fired when the app transitions from offline to online — the moment to
  /// drain the outbox and refresh the cache.
  static final _reconnected = StreamController<void>.broadcast();
  static Stream<void> get onReconnected => _reconnected.stream;

  static Future<void> init() async {
    try {
      final initial = await _connectivity.checkConnectivity();
      isOnline.value = _hasTransport(initial);
      _sub = _connectivity.onConnectivityChanged.listen((results) {
        final hasTransport = _hasTransport(results);
        if (!hasTransport) {
          _set(false);
        } else if (!isOnline.value) {
          // Transport is back; treat it as online and let the first request
          // correct us if the connection is a lie.
          _set(true);
        }
      });
    } catch (e) {
      debugPrint('[connectivity] init failed: $e');
      isOnline.value = true; // fail open — never lock a working app offline
    }
  }

  static bool _hasTransport(List<ConnectivityResult> results) =>
      results.isNotEmpty &&
      !results.every((r) => r == ConnectivityResult.none);

  /// A request just succeeded — whatever the transport says, we are online.
  static void reportReachable() => _set(true);

  /// A request just failed in a way that means the network, not the server.
  static void reportUnreachable() => _set(false);

  static void _set(bool online) {
    if (isOnline.value == online) return;
    isOnline.value = online;
    if (online) _reconnected.add(null);
  }

  static Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }
}

/// Reachability as a provider, for widgets that switch on it.
final isOnlineProvider = StreamProvider<bool>((ref) {
  final controller = StreamController<bool>();
  void listener() => controller.add(ConnectivityService.isOnline.value);
  ConnectivityService.isOnline.addListener(listener);
  controller.add(ConnectivityService.isOnline.value);
  ref.onDispose(() {
    ConnectivityService.isOnline.removeListener(listener);
    controller.close();
  });
  return controller.stream;
});
