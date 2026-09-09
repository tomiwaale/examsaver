import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/constants/app_constants.dart';
import 'core/router/app_router.dart';
import 'core/services/engagement_service.dart';
import 'core/services/home_widget_bridge.dart';
import 'core/services/notification_service.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'features/billing/providers/subscription_provider.dart';
import 'features/challenge/providers/challenge_provider.dart';
import 'features/challenge/providers/room_invites_provider.dart';
import 'features/social/providers/social_provider.dart';
import 'features/messages/providers/messages_provider.dart';
import 'features/referrals/services/deep_link_service.dart';
import 'features/referrals/services/pending_referral.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ── Web clipboard ─────────────────────────────────────────────────────────
  // Flutter paints the whole UI into a <canvas>, so the browser's own context
  // menu has no DOM text to act on — its Copy is a no-op over our content, and
  // on mobile web there is no right-click at all. While the browser menu is
  // enabled (the default on web) Flutter deliberately suppresses its own
  // selection toolbar, which left web users with no Copy/Paste/Select-all
  // anywhere. Turning the browser menu off hands those actions back to
  // Flutter's toolbar, which routes through the async Clipboard API and works
  // on both desktop and mobile web.
  if (kIsWeb) {
    try {
      await BrowserContextMenu.disableContextMenu();
    } catch (e) {
      debugPrint('[ExamSaver] Could not disable browser context menu: $e');
    }
  }

  // ── Firebase ──────────────────────────────────────────────────────────────
  try {
    if (kIsWeb) {
      await Firebase.initializeApp(options: kFirebaseWebOptions);
    } else {
      await Firebase.initializeApp();
    }
  } catch (e) {
    debugPrint('[ExamSaver] Firebase init failed: $e');
  }

  // ── Supabase ──────────────────────────────────────────────────────────────
  try {
    await Supabase.initialize(
      url: AppConstants.supabaseUrl,
      anonKey: AppConstants.supabaseAnonKey,
    );
  } catch (e) {
    debugPrint('[ExamSaver] Supabase init skipped: $e');
  }

  // ── Notifications (no-op on web via conditional export) ───────────────────
  await NotificationService.init();

  // ── Home screen widget bridge (no-op on web) ───────────────────────────────
  await HomeWidgetBridge.init();

  // ── Referral code from a /join/:code invite ────────────────────────────────
  // Restored before the first frame so a cold start from an invite link has
  // the code ready when the register screen builds its field.
  await PendingReferral.restore();

  runApp(
    const ProviderScope(
      child: ExamSaverApp(),
    ),
  );
}

class ExamSaverApp extends ConsumerWidget {
  const ExamSaverApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    ref.watch(challengeInviteSyncProvider);
    ref.watch(challengeOutcomeSyncProvider);
    ref.watch(roomInviteSyncProvider);
    ref.watch(followSyncProvider);
    ref.watch(messageSyncProvider);
    NotificationService.bindRouteHandler((route) => router.go(route));

    return _AppWithLifecycle(router: router);
  }
}

/// Wraps the app with a lifecycle observer so we can track session duration
/// and refresh subscription state when the app comes back to the foreground.
class _AppWithLifecycle extends ConsumerStatefulWidget {
  final dynamic router;
  const _AppWithLifecycle({required this.router});

  @override
  ConsumerState<_AppWithLifecycle> createState() => _AppWithLifecycleState();
}

class _AppWithLifecycleState extends ConsumerState<_AppWithLifecycle>
    with WidgetsBindingObserver {
  Timer? _heartbeatTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    EngagementService.startSession();
    _startHeartbeat();
    // Eagerly instantiate the subscription notifier so the user's plan loads on
    // cold start. It's a lazy StateNotifierProvider whose constructor kicks off
    // the initial fetch (and listens for login) — without this read nothing
    // touches it until the subscription screen, so the plan appears unloaded
    // everywhere else until then.
    ref.read(subscriptionProvider);
    // Referral invite links. Handled here rather than in build() so the
    // cold-start link is consumed exactly once.
    DeepLinkService.init((route) => widget.router.go(route));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    EngagementService.endSession();
    _stopHeartbeat();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        EngagementService.startSession();
        _startHeartbeat();
        ref.read(subscriptionProvider.notifier).fetchStatus();
        HomeWidgetBridge.syncNow();
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        EngagementService.endSession();
        _stopHeartbeat();
        break;
      default:
        break;
    }
  }

  /// Marks the current user "online" now, then every 45s while foregrounded —
  /// friends' Following tab and the admin dashboard read this via
  /// profiles.last_seen_at.
  void _startHeartbeat() {
    _sendHeartbeat();
    _heartbeatTimer?.cancel();
    _heartbeatTimer =
        Timer.periodic(const Duration(seconds: 45), (_) => _sendHeartbeat());
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  void _sendHeartbeat() {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    Supabase.instance.client
        .rpc('update_last_seen', params: {'p_user_id': user.id}).catchError((_) => null);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      scaffoldMessengerKey: NotificationService.scaffoldMessengerKey,
      routerConfig: widget.router,
      builder: (context, child) => _WebFrame(child: child),
    );
  }
}

/// On web, constrains the app to a centered, phone-width frame so it doesn't
/// stretch edge-to-edge on large screens. On mobile/desktop it's a no-op.
///
/// Text selection is deliberately NOT set up here: MaterialApp.builder runs
/// above the Navigator, so there is no Overlay ancestor for SelectableRegion
/// to mount its handles and copy toolbar into. It lives in MainShell instead.
class _WebFrame extends StatelessWidget {
  const _WebFrame({required this.child});

  /// Max width of the app frame on web. Increase for a wider layout.
  static const double _maxWidth = 480;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final content = child ?? const SizedBox.shrink();

    // Only reshape on web, and only once the viewport is wider than the frame.
    if (!kIsWeb || MediaQuery.sizeOf(context).width <= _maxWidth) {
      return content;
    }

    return ColoredBox(
      color: AppColors.surfaceVariant,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(24)),
            child: Material(
              color: AppColors.background,
              elevation: 12,
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
