import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds a referral code between the moment a friend opens an invite link and
/// the moment they finish creating their account.
///
/// Those two moments can be far apart — tap link, land in the store, install,
/// open, sign up — and on the web they are separated by a full page load. The
/// value is mirrored into SharedPreferences so it survives that, and kept in a
/// static field as well so the router's synchronous `redirect` can read it
/// without awaiting.
class PendingReferral {
  PendingReferral._();

  static const _key = 'pending_referral_code';

  static String? _cached;

  /// The code to prefill on the register screen, if any.
  static String? get code => _cached;

  /// Loaded once at startup, before the first frame, so a cold start from an
  /// invite link still has the code by the time register renders.
  static Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _cached = _normalise(prefs.getString(_key));
    } catch (e) {
      debugPrint('[PendingReferral] restore failed: $e');
    }
  }

  /// Called from the router when a /join/:code link is opened. Synchronous by
  /// design — the redirect cannot await — with the write flushed behind it.
  static void remember(String? raw) {
    final code = _normalise(raw);
    if (code == null) return;
    _cached = code;
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString(_key, code))
        .catchError((Object e) {
      debugPrint('[PendingReferral] persist failed: $e');
      return false;
    });
  }

  /// Called once the code has been handed to signUp(). Clearing on consumption
  /// rather than on a failed signup keeps a stale code from silently attaching
  /// itself to a different account months later.
  static void clear() {
    _cached = null;
    SharedPreferences.getInstance()
        .then((prefs) => prefs.remove(_key))
        .catchError((Object e) {
      debugPrint('[PendingReferral] clear failed: $e');
      return false;
    });
  }

  /// Codes are 6 chars from an unambiguous uppercase alphabet (migration 091).
  /// Anything else is junk from a mistyped or truncated link.
  static String? _normalise(String? raw) {
    final code = raw?.trim().toUpperCase();
    if (code == null || code.isEmpty) return null;
    if (!RegExp(r'^[A-Z0-9]{4,12}$').hasMatch(code)) return null;
    return code;
  }
}
