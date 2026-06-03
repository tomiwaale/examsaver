// Web stub for NotificationService.
// All methods are no-ops — push notifications and local alerts are
// not available in the browser. The public API surface matches
// notification_service_native.dart so callers compile on all platforms.

import 'package:flutter/material.dart';

class NotificationService {
  NotificationService._();

  static final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
  static final navigatorKey = GlobalKey<NavigatorState>();

  static Future<void> init() async {}

  static void bindRouteHandler(void Function(String route) handler) {}

  static Future<bool> requestPermission() async => false;

  static Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {}

  static Future<void> scheduleDailyReminder({
    required String time,
    int streak = 0,
    int dueCards = 0,
    String? materialTitle,
  }) async {}

  static Future<void> scheduleStreakAtRisk(
    int streak, {
    int dueCards = 0,
    String? materialTitle,
  }) async {}

  static Future<void> cancelStreakAtRisk() async {}

  static Future<void> onStreakUpdated({
    required int oldStreak,
    required int newStreak,
  }) async {}

  static Future<void> onStreakLost(int previousStreak) async {}

  static Future<void> onFreezeActivated() async {}

  static Future<void> onQuizComplete({
    required double pct,
    String? materialTitle,
  }) async {}

  static Future<String?> registerToken() async => null;

  static Future<void> syncTokenForCurrentUser() async {}

  static void showInAppBanner({
    required String title,
    required String body,
    String? route,
    IconData icon = Icons.notifications_rounded,
    Color? color,
  }) {
    final messenger = scaffoldMessengerKey.currentState;
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text('$title — $body'),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  static Future<void> removeToken() async {}

  static void navigate(String route) {}

  static void showInviteDialog({
    required String title,
    required String body,
    String acceptLabel = 'Accept',
    String declineLabel = 'Decline',
    required VoidCallback onAccept,
    Future<void> Function()? onDecline,
    IconData icon = Icons.bolt_rounded,
  }) {}
}
