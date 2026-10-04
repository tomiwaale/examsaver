import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

/// Activation funnel events — onboarding through the first finished quiz.
///
/// Onboarding runs before an account exists, so every event carries a
/// per-install [_deviceId] and the user id only once there is one. The admin
/// funnel (`admin_activation_funnel`, migration 113) joins on the device id so
/// the signed-out and signed-in steps line up.
///
/// Fire-and-forget by design: analytics must never block or break a screen,
/// so every failure is swallowed.
class Funnel {
  Funnel._();

  static const _deviceKey = 'funnel_device_id';
  static const _oncePrefix = 'funnel_once_';

  static Future<String>? _deviceId;

  static Future<String> _loadDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_deviceKey);
    if (existing != null) return existing;
    final created = const Uuid().v4();
    await prefs.setString(_deviceKey, created);
    return created;
  }

  static String get _platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => 'other',
    };
  }

  /// Records [event]. Names must be in the list pinned by migration 113 —
  /// anything else is rejected by the table's check constraint.
  static void track(String event, [Map<String, Object?> props = const {}]) {
    _send(event, props);
  }

  /// Records [event] at most once per install. For milestones like the first
  /// finished quiz, where later repeats would only inflate the step.
  static void trackOnce(String event, [Map<String, Object?> props = const {}]) {
    () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final key = '$_oncePrefix$event';
        if (prefs.getBool(key) ?? false) return;
        await prefs.setBool(key, true);
        await _send(event, props);
      } catch (e) {
        debugPrint('[Funnel] $event skipped: $e');
      }
    }();
  }

  static Future<void> _send(String event, Map<String, Object?> props) async {
    try {
      final deviceId = await (_deviceId ??= _loadDeviceId());
      final client = Supabase.instance.client;
      await client.from('funnel_events').insert({
        'device_id': deviceId,
        'user_id': client.auth.currentUser?.id,
        'event': event,
        'props': props,
        'platform': _platform,
      });
    } catch (e) {
      debugPrint('[Funnel] $event not recorded: $e');
    }
  }
}
