import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/providers/auth_provider.dart';
import '../models/app_notification.dart';

/// Rows the user has cleared from the bell, as `entryId -> when it was cleared`.
///
/// Most of the feed is derived from tables the app must not touch — clearing a
/// "started following you" row can't delete the follow, and clearing a DM row
/// can't delete the message. So dismissal is kept on the device instead, and
/// the feed filters against it.
///
/// The timestamp is what makes a dismissal survivable: an entry id is stable
/// per *subject* (`dm:<conversation>`, `follower:<user>`), so storing a bare
/// "hidden" flag would also swallow the next message from that same thread.
/// Comparing against the clear time hides what you saw and lets anything newer
/// through.
class DismissedNotifications extends StateNotifier<Map<String, DateTime>> {
  DismissedNotifications(this._userId) : super(const {}) {
    _load();
  }

  final String? _userId;

  // Per-user: a shared device must not carry one account's cleared rows into
  // another's bell.
  String get _key => 'dismissed_notifications_${_userId ?? 'anon'}';

  /// Cleared rows older than this are forgotten — the feed itself only reaches
  /// back 50 rows, so keeping them forever would grow a map nothing reads.
  static const _retention = Duration(days: 30);

  Future<void> _load() async {
    if (_userId == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;

      final decoded = json.decode(raw) as Map<String, dynamic>;
      final cutoff = DateTime.now().toUtc().subtract(_retention);
      final loaded = <String, DateTime>{};
      for (final entry in decoded.entries) {
        final at = DateTime.tryParse(entry.value as String);
        if (at != null && at.isAfter(cutoff)) loaded[entry.key] = at;
      }
      if (mounted) state = loaded;
    } catch (_) {
      // A corrupt or unreadable store just means nothing is hidden.
    }
  }

  Future<void> _persist(Map<String, DateTime> next) async {
    if (_userId == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        json.encode(
          next.map((id, at) => MapEntry(id, at.toIso8601String())),
        ),
      );
    } catch (_) {
      // Best effort: the row reappears on the next launch rather than blocking
      // the clear the user just asked for.
    }
  }

  /// Hides one row. Recorded at `now`, not at the row's own timestamp, so a
  /// later event on the same subject still comes through.
  Future<void> dismiss(String entryId) async {
    final next = {...state, entryId: DateTime.now().toUtc()};
    state = next;
    await _persist(next);
  }

  /// Hides everything currently listed.
  Future<void> dismissAll(Iterable<String> entryIds) async {
    final now = DateTime.now().toUtc();
    final next = {...state, for (final id in entryIds) id: now};
    state = next;
    await _persist(next);
  }

}

/// True when this row was cleared and nothing has happened on it since.
bool isDismissed(Map<String, DateTime> dismissed, NotificationEntry entry) {
  final clearedAt = dismissed[entry.id];
  return clearedAt != null && !entry.timestamp.toUtc().isAfter(clearedAt);
}

final dismissedNotificationsProvider =
    StateNotifierProvider<DismissedNotifications, Map<String, DateTime>>((ref) {
  return DismissedNotifications(ref.watch(currentUserProvider)?.id);
});
