import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../theme/app_colors.dart';
import 'haptic_service.dart';
import 'home_widget_bridge.dart';
import 'invite_dialog.dart';
import 'notification_copy.dart';
import 'push_permission.dart';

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

  /// Completes once [init] has finished. Held so callers that need the
  /// timezone database can wait for it rather than assume it.
  static Future<void>? _initFuture;

  /// Await before touching `tz.local` or scheduling anything.
  ///
  /// [init] is started after the first frame — loading the IANA database and
  /// walking the FCM platform channels is slow, and nothing the first frame
  /// draws needs either. That leaves a window where the home screen is already
  /// building and may schedule the daily reminder, so the scheduling entry
  /// points below wait on this instead of reading a `tz.local` that is not set
  /// yet. Starts init if nobody has.
  static Future<void> get ready => _initFuture ??= _init();

  static Future<void> init() => ready;

  static Future<void> _init() async {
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

  /// Set the first time this device shows the system dialog — see
  /// [resolvePermission] for why Android needs to know.
  static const _requestedKey = 'push_permission_requested';

  static Future<bool> requestPermission() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_requestedKey, true);
    } catch (e) {
      debugPrint('[Notifications] could not record the request: $e');
    }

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

  /// Current OS-level permission, read without prompting.
  static Future<PushPermission> pushPermission() async {
    try {
      final settings = await _fcm.getNotificationSettings();
      var requestedBefore = true;
      if (Platform.isAndroid &&
          settings.authorizationStatus == AuthorizationStatus.denied) {
        final prefs = await SharedPreferences.getInstance();
        requestedBefore = prefs.getBool(_requestedKey) ?? false;
      }
      return resolvePermission(
        settings.authorizationStatus,
        isAndroid: Platform.isAndroid,
        requestedBefore: requestedBefore,
      );
    } catch (e) {
      debugPrint('[Notifications] Permission check failed: $e');
      return PushPermission.prompt;
    }
  }

  /// Maps FCM's status onto ours.
  ///
  /// Android has no "not asked yet": firebase_messaging reports allowed or
  /// not, so a fresh Android 13+ install reads as denied before anything has
  /// been asked. Until this device has shown the dialog once, that denied is
  /// really [PushPermission.prompt] — otherwise nothing would ever ask, and
  /// Settings would send the user to system settings for a permission they
  /// were never offered. (Users refused under the old at-signup prompt get
  /// one more ask; Android itself stops showing the dialog after a second no.)
  @visibleForTesting
  static PushPermission resolvePermission(
    AuthorizationStatus status, {
    required bool isAndroid,
    required bool requestedBefore,
  }) {
    return switch (status) {
      AuthorizationStatus.authorized ||
      AuthorizationStatus.provisional =>
        PushPermission.granted,
      AuthorizationStatus.denied => isAndroid && !requestedBefore
          ? PushPermission.prompt
          : PushPermission.denied,
      AuthorizationStatus.notDetermined => PushPermission.prompt,
    };
  }

  static PushPermissionHelp permissionHelp() => PushPermissionHelp(
        title: 'Notifications are turned off for ExamSaver',
        steps: Platform.isIOS
            ? const [
                'Open Settings → Notifications → ExamSaver.',
                'Switch on Allow Notifications.',
              ]
            : const [
                'Open Settings → Apps → ExamSaver → Notifications.',
                'Switch notifications on.',
              ],
        canOpenSettings: true,
      );

  static Future<bool> openSystemSettings() => openAppSettings();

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
      // Android and iOS surface the push image on different sub-objects.
      final imageUrl =
          notification.android?.imageUrl ?? notification.apple?.imageUrl;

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
          imageUrl: imageUrl,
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
    String? imageUrl,
  }) async {
    final imagePath =
        imageUrl == null ? null : await _downloadNotificationImage(imageUrl);

    await _localNotifications.show(
      id,
      title,
      body,
      _details(imagePath: imagePath, title: title, body: body),
      payload: payload,
    );
  }

  /// iOS resolves an attachment's type from its file extension and silently
  /// drops the image if it can't, so the temp file has to be named correctly.
  /// Android decodes the bytes directly and doesn't care.
  static String _imageExtension(String? contentType, String url) {
    switch (contentType?.split(';').first.trim().toLowerCase()) {
      case 'image/png':
        return 'png';
      case 'image/webp':
        return 'webp';
      case 'image/gif':
        return 'gif';
      case 'image/jpeg':
        return 'jpg';
    }

    final urlExtension =
        Uri.tryParse(url)?.path.split('.').last.toLowerCase() ?? '';
    return const {'png', 'webp', 'gif', 'jpg', 'jpeg'}.contains(urlExtension)
        ? urlExtension
        : 'jpg';
  }

  /// Pulls a push image down to a temp file so it can be rendered inline.
  ///
  /// Only needed while the app is foregrounded — in that case we build the
  /// notification ourselves, and the plugin can only read images off disk.
  /// When the app is backgrounded the OS fetches the URL itself.
  ///
  /// Returns null on any failure: a notification without its picture still
  /// beats no notification at all.
  static Future<String?> _downloadNotificationImage(String url) async {
    try {
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        debugPrint('[FCM] Image fetch returned ${response.statusCode}');
        return null;
      }

      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/push_${DateTime.now().millisecondsSinceEpoch}'
        '.${_imageExtension(response.headers['content-type'], url)}',
      );
      await file.writeAsBytes(response.bodyBytes);
      return file.path;
    } catch (error) {
      debugPrint('[FCM] Could not load notification image: $error');
      return null;
    }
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

  /// [imagePath] is a local file path — see [_downloadNotificationImage].
  /// When set, Android renders it as an expandable big picture and iOS
  /// attaches it to the alert.
  static NotificationDetails _details({
    String? imagePath,
    String? title,
    String? body,
  }) =>
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDesc,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          enableVibration: true,
          vibrationPattern: _vibrationPattern,
          styleInformation: imagePath == null
              ? null
              : BigPictureStyleInformation(
                  FilePathAndroidBitmap(imagePath),
                  contentTitle: title,
                  summaryText: body,
                ),
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          attachments: imagePath == null
              ? null
              : [DarwinNotificationAttachment(imagePath)],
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
    await ready;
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
    await ready;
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
    // A session just completed (regardless of whether the streak itself
    // incremented) — the widget's practice question may now be stale too.
    unawaited(HomeWidgetBridge.syncNow(streak: newStreak, studiedToday: true));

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

  // ── Called after restore_streak() brings a broken streak back ─────────────
  //
  // The restored chain is not safe yet — it still needs today's session to
  // survive the night — so the "at risk" warning deliberately stays armed.

  static Future<void> onStreakRestored(int restoredStreak) async {
    await HapticService.streakMilestone();
    unawaited(HomeWidgetBridge.syncNow(streak: restoredStreak));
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

  /// Re-registers this device's token for the signed-in user — but only when
  /// permission is already granted. Asking is the pre-prompt's job
  /// (push_preprompt.dart); on the web, getToken() would otherwise raise the
  /// browser's permission dialog itself, cold, on every sign-in.
  static Future<void> syncTokenForCurrentUser() async {
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;
      if (await pushPermission() != PushPermission.granted) return;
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
      builder: (_) => InviteDialog(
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

