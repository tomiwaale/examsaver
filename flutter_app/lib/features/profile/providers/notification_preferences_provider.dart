import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/notification_service.dart';
import '../../../core/services/push_permission.dart';
import '../../auth/providers/auth_provider.dart';

// ── Model ─────────────────────────────────────────────────────────────────────

class NotificationPreferences {
  final bool pushEnabled;
  final bool dailyReminder;
  final bool streakAlerts;
  final bool friendActivity;
  final bool reviewReminders;

  const NotificationPreferences({
    this.pushEnabled = true,
    this.dailyReminder = true,
    this.streakAlerts = true,
    this.friendActivity = false,
    this.reviewReminders = true,
  });

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) {
    return NotificationPreferences(
      pushEnabled: json['push_enabled'] as bool? ?? true,
      dailyReminder: json['daily_reminder'] as bool? ?? true,
      streakAlerts: json['streak_alerts'] as bool? ?? true,
      friendActivity: json['friend_activity'] as bool? ?? false,
      reviewReminders: json['review_reminders'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'push_enabled': pushEnabled,
        'daily_reminder': dailyReminder,
        'streak_alerts': streakAlerts,
        'friend_activity': friendActivity,
        'review_reminders': reviewReminders,
      };

  NotificationPreferences copyWith({
    bool? pushEnabled,
    bool? dailyReminder,
    bool? streakAlerts,
    bool? friendActivity,
    bool? reviewReminders,
  }) {
    return NotificationPreferences(
      pushEnabled: pushEnabled ?? this.pushEnabled,
      dailyReminder: dailyReminder ?? this.dailyReminder,
      streakAlerts: streakAlerts ?? this.streakAlerts,
      friendActivity: friendActivity ?? this.friendActivity,
      reviewReminders: reviewReminders ?? this.reviewReminders,
    );
  }
}

// ── Notifier ──────────────────────────────────────────────────────────────────

class NotificationPreferencesNotifier
    extends AsyncNotifier<NotificationPreferences> {
  SupabaseClient get _db => Supabase.instance.client;

  @override
  Future<NotificationPreferences> build() async {
    final userId = ref.watch(currentUserProvider)?.id;
    if (userId == null) return const NotificationPreferences();
    return _fetch(userId);
  }

  Future<NotificationPreferences> _fetch(String userId) async {
    try {
      final res = await _db
          .from('profiles')
          .select('notification_preferences')
          .eq('id', userId)
          .single();
      final raw = res['notification_preferences'];
      if (raw == null) return const NotificationPreferences();
      return NotificationPreferences.fromJson(
          Map<String, dynamic>.from(raw as Map));
    } catch (e) {
      debugPrint('[NotifPrefs] fetch error: $e');
      return const NotificationPreferences();
    }
  }

  Future<void> save(NotificationPreferences prefs) async {
    final userId = ref.read(currentUserProvider)?.id;
    if (userId == null) return;

    // Optimistic update
    state = AsyncData(prefs);

    try {
      await _db
          .from('profiles')
          .update({'notification_preferences': prefs.toJson()})
          .eq('id', userId);
    } catch (e) {
      debugPrint('[NotifPrefs] update error: $e');
      // Roll back to the persisted value
      state = AsyncData(await _fetch(userId));
    }
  }
}

// ── Provider ──────────────────────────────────────────────────────────────────

final notificationPreferencesProvider =
    AsyncNotifierProvider<NotificationPreferencesNotifier, NotificationPreferences>(
  NotificationPreferencesNotifier.new,
);

/// Platform permission, which overrides every preference above: while this is
/// [PushPermission.denied] nothing we send can be delivered, however the
/// toggles are set. Invalidate it to re-read after the user has been sent to
/// browser or system settings.
final pushPermissionProvider = FutureProvider<PushPermission>(
  (ref) => NotificationService.pushPermission(),
);
