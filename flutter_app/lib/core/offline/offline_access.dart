/// Whether offline study is available to the signed-in user right now.
///
/// Offline access is a premium entitlement — it is already sold as one on the
/// paywall — and the plan that grants it arrives asynchronously from the
/// backend. Rather than thread that answer through every call site that might
/// want to read or write the cache, the subscription notifier pushes it here
/// once and everything reads it from one place, in the same style as
/// [AppUpdateService]'s build identity.
///
/// It fails closed: until the backend has confirmed a premium plan, nothing is
/// cached and nothing is queued.
library;

import 'package:flutter/foundation.dart';

import 'offline_store.dart';
import 'outbox.dart';

class OfflineAccess {
  OfflineAccess._();

  static const _kEntitlement = 'offline_entitlement';

  static bool _enabled = false;

  /// True when this user's plan includes offline study.
  static bool get enabled => _enabled;

  /// Re-apply the last entitlement the server confirmed.
  ///
  /// Called at startup, before anything touches the network, and it is what
  /// makes offline study work on a cold start with no signal at all. The plan
  /// itself is only knowable by asking `/billing/status`, so without a
  /// remembered answer a premium user launching in airplane mode would be
  /// treated as free — locked out of the cache their subscription paid for at
  /// exactly the moment it matters.
  static Future<void> restore() async {
    final enabled = OfflineStore.meta(_kEntitlement) == 'true';
    _enabled = enabled;
    notifier.value = enabled;
    OfflineStore.cachingEnabled = enabled;
  }

  /// Notifies when the entitlement changes, so a screen showing offline state
  /// can rebuild.
  static final ValueNotifier<bool> notifier = ValueNotifier(false);

  /// Apply the entitlement from the user's current plan.
  ///
  /// Only ever call this with an answer the server actually gave. A failed
  /// `/billing/status` call leaves the client looking like a free user, and
  /// passing that here would wipe the cache the moment the user lost signal —
  /// destroying the library precisely when it is the only one they have.
  ///
  /// On a real downgrade the cached library is dropped: it is paid content, and
  /// keeping it would quietly extend the benefit past the subscription. The
  /// outbox is deliberately kept — reviews done while the user was still
  /// premium are their own work and still deserve to reach the server.
  static Future<void> update(bool hasOfflineMode) async {
    await OfflineStore.putMeta(_kEntitlement, hasOfflineMode.toString());
    // Asserted before the early return, not after. The store can be re-opened
    // (or open later than this class first learned the plan), and a flag that
    // only moves on a *change* would leave a freshly opened store refusing
    // every write while this class still believed caching was on.
    OfflineStore.cachingEnabled = hasOfflineMode;
    if (_enabled == hasOfflineMode) return;
    _enabled = hasOfflineMode;
    notifier.value = hasOfflineMode;
    if (!hasOfflineMode) {
      await OfflineStore.clearContent();
    }
  }

  /// Hand the cache to a different user, discarding anything the previous one
  /// left behind — including their queued work, which must never be replayed
  /// under someone else's credentials.
  static Future<void> switchUser(String? userId) async {
    if (OfflineStore.boundUserId != userId) {
      await Outbox.clear();
    }
    await OfflineStore.bindUser(userId);
  }
}
