// Web implementation of NotificationService.
//
// Uses FCM web push (firebase_messaging) so browser users get challenge /
// room-invite notifications. Local scheduled notifications (daily reminders,
// streak alerts) are not available in the browser and remain no-ops; immediate
// "show" calls fall back to an in-app banner.

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/app_colors.dart';
import 'invite_dialog.dart';
import 'push_permission.dart';

class NotificationService {
  NotificationService._();

  static final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
  static final navigatorKey = GlobalKey<NavigatorState>();
  static void Function(String route)? _routeHandler;
  static String? _pendingRoute;

  static bool get _firebaseReady => Firebase.apps.isNotEmpty;

  // ── Initialise ─────────────────────────────────────────────────────────────

  static Future<void> init() async {
    if (!_firebaseReady) return;

    // Foreground pushes: the browser won't show a system notification while
    // the tab is focused, so surface them as in-app banners instead.
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      final notification = message.notification;
      if (notification == null) return;

      final type = message.data['type'] as String?;
      final route = message.data['route'] as String?;

      showInAppBanner(
        title: notification.title ?? '',
        body: notification.body ?? '',
        route: route,
        actionLabel: type == 'new_follower' ? 'Follow back' : 'Open',
        icon: type == 'new_follower'
            ? Icons.person_add_rounded
            : Icons.notifications_rounded,
      );
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _dispatchRoute(message.data['route'] as String?);
    });
  }

  static void bindRouteHandler(void Function(String route) handler) {
    _routeHandler = handler;
    if (_pendingRoute != null) {
      final route = _pendingRoute!;
      _pendingRoute = null;
      handler(route);
    }
  }

  // ── Permission + token ─────────────────────────────────────────────────────

  static Future<bool> requestPermission() async {
    if (!_firebaseReady) return false;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      final granted =
          settings.authorizationStatus == AuthorizationStatus.authorized;
      debugPrint('[Notifications] Web permission granted: $granted');
      return granted;
    } catch (e) {
      debugPrint('[Notifications] Web permission request failed: $e');
      return false;
    }
  }

  /// Reads the browser's current answer without prompting.
  ///
  /// Worth checking before [requestPermission]: once a site is denied the
  /// browser resolves the request as denied without showing anything, so a
  /// blocked user would otherwise just see the toggle silently fail.
  static Future<PushPermission> pushPermission() async {
    final notification = globalContext.getProperty<JSObject?>('Notification'.toJS);
    if (notification == null) return PushPermission.unsupported;

    final value =
        notification.getProperty<JSString?>('permission'.toJS)?.toDart;
    return switch (value) {
      'granted' => PushPermission.granted,
      'denied' => PushPermission.denied,
      'default' => PushPermission.prompt,
      _ => PushPermission.unsupported,
    };
  }

  /// Where this particular browser hides the setting. The wording has to be
  /// specific — "check your browser settings" is useless to most people.
  static PushPermissionHelp permissionHelp() {
    final ua = _userAgent().toLowerCase();
    final isAndroid = ua.contains('android');
    final isApplePhone = ua.contains('iphone') ||
        ua.contains('ipad') ||
        ua.contains('ipod') ||
        (ua.contains('macintosh') && ua.contains('mobile'));

    if (isApplePhone) {
      // iOS only delivers web push to a site installed on the Home Screen,
      // so a plain Safari tab has nothing to re-enable.
      return const PushPermissionHelp(
        title: 'Notifications need the Home Screen app on iPhone and iPad',
        steps: [
          'Tap the Share button, then "Add to Home Screen".',
          'Open ExamSaver from the Home Screen icon and allow notifications when asked.',
          'Already added it? Turn it on in iOS Settings → Notifications → ExamSaver.',
        ],
      );
    }

    final isFirefox = ua.contains('firefox') || ua.contains('fxios');
    final isEdge = ua.contains('edg/') || ua.contains('edgios');
    final isChromium = ua.contains('chrome') ||
        ua.contains('crios') ||
        ua.contains('opr/') ||
        isEdge;
    final isSafari = !isChromium && !isFirefox && ua.contains('safari');

    if (isFirefox) {
      return const PushPermissionHelp(
        title: 'Notifications are blocked in Firefox',
        steps: [
          'Click the padlock to the left of the web address.',
          'Find "Send Notifications — Blocked" and click the ✕ beside it.',
          'Reload this page, then switch notifications back on here.',
        ],
      );
    }

    if (isSafari) {
      return const PushPermissionHelp(
        title: 'Notifications are blocked in Safari',
        steps: [
          'Open Safari → Settings → Websites → Notifications.',
          'Find this site in the list and set it to Allow.',
          'Reload this page.',
        ],
      );
    }

    if (isChromium && isAndroid) {
      return PushPermissionHelp(
        title: 'Notifications are blocked in ${isEdge ? 'Edge' : 'your browser'}',
        steps: const [
          'Tap the icon just left of the web address.',
          'Tap Permissions → Notifications and switch it on.',
          'Reload this page.',
        ],
      );
    }

    if (isChromium) {
      return PushPermissionHelp(
        title: 'Notifications are blocked in ${isEdge ? 'Edge' : 'Chrome'}',
        steps: const [
          'Click the icon just left of the web address — a padlock or sliders.',
          'Set Notifications to Allow (use "Allow" rather than "Reset" so you '
              'do not have to be asked again).',
          'Reload this page.',
        ],
      );
    }

    return const PushPermissionHelp(
      title: 'Notifications are blocked by your browser',
      steps: [
        'Open your browser\'s site settings for this page — usually behind the '
            'padlock or sliders icon next to the web address.',
        'Set Notifications to Allow.',
        'Reload this page.',
      ],
    );
  }

  /// Browsers have no settings screen an app can open for the user.
  static Future<bool> openSystemSettings() async => false;

  static String _userAgent() {
    final navigator = globalContext.getProperty<JSObject?>('navigator'.toJS);
    if (navigator == null) return '';
    return navigator.getProperty<JSString?>('userAgent'.toJS)?.toDart ?? '';
  }

  static Future<String?> registerToken() async {
    if (!_firebaseReady) return null;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return null;

      await _persistToken(token);
      debugPrint('[FCM] Web token registered: ${token.substring(0, 20)}...');
      return token;
    } catch (e) {
      debugPrint('[FCM] Web token registration failed: $e');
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
      'platform': 'web',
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
      debugPrint('[FCM] Web token sync failed: $e');
    }
  }

  static Future<void> removeToken() async {
    if (!_firebaseReady) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;

      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;

      await Supabase.instance.client
          .from('device_tokens')
          .delete()
          .eq('user_id', userId)
          .eq('token', token);

      await FirebaseMessaging.instance.deleteToken();
      debugPrint('[FCM] Web token removed');
    } catch (e) {
      debugPrint('[FCM] Web token removal failed: $e');
    }
  }

  // ── Immediate notifications → in-app banner ────────────────────────────────

  static Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    showInAppBanner(title: title, body: body, route: payload);
  }

  // ── Scheduled local notifications — unavailable in the browser ─────────────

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

  static Future<void> onStreakRestored(int restoredStreak) async {}

  static Future<void> onQuizComplete({
    required double pct,
    String? materialTitle,
  }) async {}

  // ── In-app UI ──────────────────────────────────────────────────────────────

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

  // ── Helpers ────────────────────────────────────────────────────────────────

  static void _dispatchRoute(String? route) {
    if (route == null || route.isEmpty) return;
    final normalised = route.startsWith('/') ? route : '/$route';
    final handler = _routeHandler;
    if (handler == null) {
      _pendingRoute = normalised;
      return;
    }
    handler(normalised);
  }
}
