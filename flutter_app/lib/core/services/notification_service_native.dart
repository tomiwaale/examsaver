import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../theme/app_colors.dart';
import 'haptic_service.dart';
import 'notification_copy.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Notification IDs — fixed so we can cancel/replace specific notifications
// ─────────────────────────────────────────────────────────────────────────────
class _NID {
  static const dailyReminder = 1;
  static const streakAtRisk = 2;
  static const streakMilestone = 3;
  static const streakLost = 4;
  static const quizComplete = 10;
}

// ─────────────────────────────────────────────────────────────────────────────
// Streak milestones that trigger a celebration notification + rumble haptic
// ─────────────────────────────────────────────────────────────────────────────
const _milestones = {7, 14, 30, 50, 100, 200, 365};

// ─────────────────────────────────────────────────────────────────────────────
// Background message handler — must be a top-level function
@pragma('vm:entry-point')
Future<void> _firebaseBackgroundHandler(RemoteMessage message) async {
  debugPrint('[FCM] Background message: ${message.messageId}');
}

// ─────────────────────────────────────────────────────────────────────────────

class NotificationService {
  NotificationService._();

  static final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
  static final navigatorKey = GlobalKey<NavigatorState>();
  static final _localNotifications = FlutterLocalNotificationsPlugin();
  static final _fcm = FirebaseMessaging.instance;
  static StreamSubscription<String>? _tokenRefreshSubscription;
  static void Function(String route)? _routeHandler;
  static String? _pendingRoute;

  static const _channelId = 'examsaver_notifications';
  static const _channelName = 'ExamSaver Notifications';
  static const _channelDesc =
      'Study reminders, streak alerts, and friend activity';

  // ── Initialise ─────────────────────────────────────────────────────────────

  static Future<void> init() async {
    tz.initializeTimeZones();
    final localTz = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(localTz));

    await _initLocalNotifications();
    await _initFCM();
  }

  static Future<void> _initLocalNotifications() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _localNotifications.initialize(
      const InitializationSettings(android: androidSettings, iOS: iosSettings),
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );

    if (Platform.isAndroid) {
      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(
            AndroidNotificationChannel(
              _channelId,
              _channelName,
              description: _channelDesc,
              importance: Importance.high,
              enableVibration: true,
              vibrationPattern: Int64List.fromList([0, 250, 150, 250]),
            ),
          );
    }
  }

  // ── Request permission (call once after login, not at cold start) ──────────

  static Future<bool> requestPermission() async {
    // iOS / macOS — FCM drives the system dialog
    final settings = await _fcm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    // Android 13+ — local notifications plugin handles the runtime dialog
    if (Platform.isAndroid) {
      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    }

    final granted =
        settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;
    debugPrint('[Notifications] Permission granted: $granted');
    return granted;
  }

  static Future<void> _initFCM() async {
    FirebaseMessaging.onBackgroundMessage(_firebaseBackgroundHandler);

    await _fcm.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    // Show FCM messages while app is foregrounded
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      final notification = message.notification;
      if (notification == null) return;

      final type = message.data['type'] as String?;
      final route = message.data['route'] as String?;

      if (type == 'new_follower') {
        // Show an actionable in-app banner so the user can follow back immediately.
        showInAppBanner(
          title: notification.title ?? 'New follower!',
          body: notification.body ?? '',
          route: route,
          actionLabel: 'Follow back',
          icon: Icons.person_add_rounded,
        );
      } else {
        show(
          id: message.hashCode,
          title: notification.title ?? '',
          body: notification.body ?? '',
          payload: route,
        );
      }
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _dispatchRoute(message.data['route'] as String?);
    });

    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = _fcm.onTokenRefresh.listen((token) {
      unawaited(_persistToken(token));
    });

    final initialMessage = await _fcm.getInitialMessage();
    _dispatchRoute(initialMessage?.data['route'] as String?);
  }

  static void bindRouteHandler(void Function(String route) handler) {
    _routeHandler = handler;
    if (_pendingRoute != null) {
      final route = _pendingRoute!;
      _pendingRoute = null;
      handler(route);
    }
  }

  // ── Show an immediate local notification ───────────────────────────────────

  static Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    await _localNotifications.show(
      id,
      title,
      body,
      _details(),
      payload: payload,
    );
  }

  // ── Schedule a notification at a specific local time ───────────────────────

  static Future<void> _schedule({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    String? payload,
  }) async {
    await _localNotifications.zonedSchedule(
      id,
      title,
      body,
      scheduledDate,
      _details(),
      payload: payload,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  static final _vibrationPattern = Int64List.fromList([0, 250, 150, 250]);

  static NotificationDetails _details() => NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDesc,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          enableVibration: true,
          vibrationPattern: _vibrationPattern,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

  // ── Daily reminder ─────────────────────────────────────────────────────────
  // Schedules (or replaces) the daily reminder for today/tomorrow at [time].
  // Call whenever the user changes their reminder time in settings.

  static Future<void> scheduleDailyReminder({
    required String time, // "HH:MM"
    required int streak,
    int dueCards = 0,
    String? materialTitle,
  }) async {
    await _localNotifications.cancel(_NID.dailyReminder);

    final parts = time.split(':');
    final hour = int.parse(parts[0]);
    final minute = int.parse(parts[1]);

    var scheduled = _todayAt(hour, minute);
    if (scheduled.isBefore(tz.TZDateTime.now(tz.local))) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    final copy = NotificationCopy.dailyReminder(
      streak,
      dueCards: dueCards,
      materialTitle: materialTitle,
    );
    await _schedule(
      id: _NID.dailyReminder,
      title: copy.title,
      body: copy.body,
      scheduledDate: scheduled,
      payload: '/home',
    );
  }

  // ── Streak at risk (scheduled for 8 PM tonight) ────────────────────────────
  // Call on app open if the user hasn't studied today.
  // Automatically cancelled when the user does study (see onStreakUpdated).

  static Future<void> scheduleStreakAtRisk(
    int streak, {
    int dueCards = 0,
    String? materialTitle,
  }) async {
    await _localNotifications.cancel(_NID.streakAtRisk);

    final eightPM = _todayAt(20, 0);
    if (eightPM.isBefore(tz.TZDateTime.now(tz.local))) return; // already past

    final copy = NotificationCopy.streakAtRisk(
      streak,
      dueCards: dueCards,
      materialTitle: materialTitle,
    );
    await _schedule(
      id: _NID.streakAtRisk,
      title: copy.title,
      body: copy.body,
      scheduledDate: eightPM,
      payload: '/practice',
    );
  }

  static Future<void> cancelStreakAtRisk() async {
    await _localNotifications.cancel(_NID.streakAtRisk);
  }

  // ── Called after update_streak() RPC ──────────────────────────────────────
  // Pass oldStreak (before the session) and newStreak (after).

  static Future<void> onStreakUpdated({
    required int oldStreak,
    required int newStreak,
  }) async {
    if (newStreak <= oldStreak) return; // no increment, nothing to do

    // Cancel the "at risk" warning — user already studied today
    await cancelStreakAtRisk();

    // Haptic for every increment
    await HapticService.streakIncrement();

    // Extra celebration on milestones
    if (_milestones.contains(newStreak)) {
      await HapticService.streakMilestone();
      final copy = NotificationCopy.streakMilestone(newStreak);
      await show(
        id: _NID.streakMilestone,
        title: copy.title,
        body: copy.body,
        payload: '/home',
      );
    }
  }

  // ── Called after check_streak_reset() zeros the streak ────────────────────

  static Future<void> onStreakLost(int previousStreak) async {
    await HapticService.streakLost();
    final copy = NotificationCopy.streakLost(previousStreak);
    await show(
      id: _NID.streakLost,
      title: copy.title,
      body: copy.body,
      payload: 'home',
    );
  }

  // ── Called when user activates a streak freeze ─────────────────────────────

  static Future<void> onFreezeActivated() async {
    await HapticService.freezeActivated();
    await cancelStreakAtRisk();
  }

  // ── Called when a quiz / flashcard / fill-blank session completes ──────────

  static Future<void> onQuizComplete({
    required double pct,
    String? materialTitle,
  }) async {
    await HapticService.quizComplete(pct);
    final copy = NotificationCopy.quizComplete(pct, materialTitle: materialTitle);
    await show(
      id: _NID.quizComplete,
      title: copy.title,
      body: copy.body,
      payload: '/practice',
    );
  }

  // ── Token management ───────────────────────────────────────────────────────

  static Future<String?> registerToken() async {
    try {
      final token = await _fcm.getToken();
      if (token == null) return null;

      await _persistToken(token);
      debugPrint('[FCM] Token registered: ${token.substring(0, 20)}...');
      return token;
    } catch (e) {
      debugPrint('[FCM] Token registration failed: $e');
      return null;
    }
  }

  static Future<void> _persistToken(String token) async {
    if (token.isEmpty) return;

    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;

    await Supabase.instance.client.from('device_tokens').upsert({
      'user_id': userId,
      'token': token,
      'platform': Platform.isAndroid ? 'android' : 'ios',
      'updated_at': DateTime.now().toIso8601String(),
    }, onConflict: 'user_id, token');
  }

  static Future<void> syncTokenForCurrentUser() async {
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;
      await registerToken();
    } catch (e) {
      debugPrint('[FCM] Token sync failed: $e');
    }
  }

  static void showInAppBanner({
    required String title,
    required String body,
    String? route,
    String actionLabel = 'Open',
    IconData? icon,
  }) {
    final messenger = scaffoldMessengerKey.currentState;
    if (messenger == null) return;

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          duration: const Duration(seconds: 6),
          backgroundColor: AppColors.textPrimary,
          content: Row(
            children: [
              if (icon != null) ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: AppColors.warning, size: 22),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ],
          ),
          action: route == null || route.isEmpty
              ? null
              : SnackBarAction(
                  label: actionLabel,
                  onPressed: () => _dispatchRoute(route),
                ),
        ),
      );
  }

  static void navigate(String route) => _dispatchRoute(route);

  static void showInviteDialog({
    required String title,
    required String body,
    String acceptLabel = 'Accept',
    String declineLabel = 'Decline',
    required VoidCallback onAccept,
    Future<void> Function()? onDecline,
    IconData icon = Icons.bolt_rounded,
  }) {
    final context = navigatorKey.currentContext;
    if (context == null) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _InviteDialog(
        title: title,
        body: body,
        acceptLabel: acceptLabel,
        declineLabel: declineLabel,
        onAccept: onAccept,
        onDecline: onDecline,
        icon: icon,
      ),
    );
  }

  static Future<void> removeToken() async {
    try {
      final token = await _fcm.getToken();
      if (token == null) return;

      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;

      await Supabase.instance.client
          .from('device_tokens')
          .delete()
          .eq('user_id', userId)
          .eq('token', token);

      await _fcm.deleteToken();
      debugPrint('[FCM] Token removed');
    } catch (e) {
      debugPrint('[FCM] Token removal failed: $e');
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  static tz.TZDateTime _todayAt(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    return tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
  }

  static void _onNotificationTapped(NotificationResponse response) {
    debugPrint('[Notifications] Tapped: ${response.payload}');
    _dispatchRoute(response.payload);
  }

  static void _dispatchRoute(String? route) {
    if (route == null || route.isEmpty) return;
    // Ensure the route starts with '/' so go_router can match it.
    final normalised = route.startsWith('/') ? route : '/$route';
    final handler = _routeHandler;
    if (handler == null) {
      _pendingRoute = normalised;
      return;
    }
    handler(normalised);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Global invite dialog — shown on top of any screen via the navigator key
// ─────────────────────────────────────────────────────────────────────────────

class _InviteDialog extends StatefulWidget {
  final String title;
  final String body;
  final String acceptLabel;
  final String declineLabel;
  final VoidCallback onAccept;
  final Future<void> Function()? onDecline;
  final IconData icon;

  const _InviteDialog({
    required this.title,
    required this.body,
    required this.acceptLabel,
    required this.declineLabel,
    required this.onAccept,
    this.onDecline,
    required this.icon,
  });

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  bool _declining = false;

  void _handleAccept() {
    Navigator.of(context).pop();
    widget.onAccept();
  }

  Future<void> _handleDecline() async {
    if (_declining) return;
    setState(() => _declining = true);
    try {
      await widget.onDecline?.call();
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 40),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 28,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
                decoration: const BoxDecoration(
                  gradient: AppColors.primaryGradient,
                ),
                child: Column(
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(widget.icon, color: Colors.white, size: 30),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      widget.title,
                      style: const TextStyle(
                        fontFamily: 'Nunito',
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                child: Column(
                  children: [
                    Text(
                      widget.body,
                      style: const TextStyle(
                        fontFamily: 'Nunito',
                        fontSize: 14,
                        color: AppColors.textSecondary,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: AppColors.primaryGradient,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: ElevatedButton(
                          onPressed: _declining ? null : _handleAccept,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Text(
                            widget.acceptLabel,
                            style: const TextStyle(
                              fontFamily: 'Nunito',
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: _declining ? null : _handleDecline,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _declining
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.textSecondary,
                                ),
                              )
                            : Text(
                                widget.declineLabel,
                                style: const TextStyle(
                                  fontFamily: 'Nunito',
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
