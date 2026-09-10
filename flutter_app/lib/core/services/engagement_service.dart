import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Tracks session duration and feature usage for engagement analytics.
///
/// Session tracking:
///   Call [startSession] when the app comes to the foreground and
///   [endSession] when it goes to the background or is closed.
///
/// Feature tracking:
///   Call [logFeature] (or let [routeToFeature] + the router listener do it)
///   whenever the user navigates to a major feature area.
class EngagementService {
  EngagementService._();

  static SupabaseClient get _db => Supabase.instance.client;

  static bool _isIgnorableBackgroundError(Object error) {
    final value = error.toString().toLowerCase();
    return value.contains('authretryablefetchexception') ||
        value.contains('failed host lookup') ||
        value.contains('socketexception') ||
        value.contains('connection refused') ||
        value.contains('connection reset') ||
        value.contains('network is unreachable') ||
        value.contains('operation timed out') ||
        value.contains('connection closed');
  }

  // ── Session state ──────────────────────────────────────────────────────────
  static String? _sessionId;

  // ── Session tracking ───────────────────────────────────────────────────────

  /// Inserts a new session row and stores the id for later update.
  static Future<void> startSession() async {
    final user = _db.auth.currentUser;
    if (user == null) return;

    // End any lingering session before starting a new one.
    await endSession();

    try {
      final res = await _db
          .from('app_sessions')
          .insert({'user_id': user.id})
          .select('id')
          .single();
      _sessionId = res['id'] as String?;
    } catch (e) {
      if (!_isIgnorableBackgroundError(e)) {
        debugPrint('[Engagement] startSession error: $e');
      }
    }
  }

  /// Updates the current session row with ended_at (triggers duration calc).
  static Future<void> endSession() async {
    final id = _sessionId;
    if (id == null) return;
    _sessionId = null;

    try {
      await _db
          .from('app_sessions')
          .update({'ended_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', id);
    } catch (e) {
      if (!_isIgnorableBackgroundError(e)) {
        debugPrint('[Engagement] endSession error: $e');
      }
    }
  }

  // ── Feature tracking ───────────────────────────────────────────────────────

  static String? _lastFeature;

  /// Logs a feature visit. De-duplicates consecutive identical features so
  /// navigating within the same section doesn't spam the table.
  static Future<void> logFeature(String feature) async {
    if (feature == _lastFeature) return;
    _lastFeature = feature;

    final user = _db.auth.currentUser;
    if (user == null) return;

    try {
      await _db.from('feature_events').insert({
        'user_id': user.id,
        'feature': feature,
      });
    } catch (e) {
      if (!_isIgnorableBackgroundError(e)) {
        debugPrint('[Engagement] logFeature error: $e');
      }
    }
  }

  /// Maps a route path (from GoRouter) to a feature label.
  /// Returns null for routes we don't want to track (auth, splash, etc.).
  static String? routeToFeature(String location) {
    if (location.startsWith('/practice/flashcards')) return 'flashcards';
    if (location.startsWith('/practice/mcq'))        return 'mcq';
    if (location.startsWith('/practice/fill-blank')) return 'fill_blank';
    if (location.startsWith('/practice/summary'))    return 'summary';
    if (location.startsWith('/practice'))            return 'practice';
    if (location.startsWith('/materials'))           return 'materials';
    if (location.startsWith('/social'))              return 'social';
    if (location.startsWith('/profile'))             return 'profile';
    if (location.startsWith('/chat'))                return 'chat';
    if (location.startsWith('/challenge'))           return 'challenge';
    if (location.startsWith('/room'))                return 'quiz_room';
    if (location.startsWith('/home'))                return 'home';
    return null; // splash, auth, onboarding — not tracked
  }
}
