import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/constants/app_constants.dart';
import 'core/offline/connectivity.dart';
import 'core/offline/offline_access.dart';
import 'core/offline/offline_store.dart';
import 'core/offline/outbox.dart';
import 'core/router/app_router.dart';
import 'core/services/app_update_service.dart';
import 'core/services/engagement_service.dart';
import 'core/services/home_widget_bridge.dart';
import 'core/services/notification_service.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/providers/auth_provider.dart';
import 'features/billing/providers/subscription_provider.dart';
import 'features/challenge/providers/challenge_provider.dart';
import 'features/challenge/providers/room_invites_provider.dart';
import 'features/social/providers/social_provider.dart';
import 'features/messages/providers/messages_provider.dart';
import 'features/notifications/providers/notifications_provider.dart';
import 'features/practice/services/library_sync.dart';
import 'features/practice/services/offline_practice.dart';
import 'features/referrals/services/deep_link_service.dart';
import 'features/referrals/services/pending_referral.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ── Font licence ──────────────────────────────────────────────────────────
  // Inter is under the SIL Open Font License, which requires the licence to be
  // distributed with the font. Registering it here puts it in the same list as
  // every package licence, reachable from showLicensePage. The callback is
  // lazy — Flutter only drains this stream if someone opens that page, so it
  // costs nothing at startup.
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/Inter-LICENSE.txt');
    yield LicenseEntryWithLineBreaks(const ['Inter'], text);
  });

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

  // ── Pre-frame init ────────────────────────────────────────────────────────
  // Everything here has to be settled before the first frame, so it runs
  // concurrently rather than one await after another. The groups below are
  // independent of each other; only the offline chain has an internal order.
  //
  // Each of these used to be its own top-level await, which meant cold start
  // paid the sum of every platform channel round-trip, disk read and network
  // handshake in turn. Now it pays the slowest one.
  await Future.wait([
    // Firebase first-party init. Needed before any Firebase plugin call, so
    // the deferred FCM setup below waits on this having finished.
    _guard('Firebase init', () async {
      if (kIsWeb) {
        await Firebase.initializeApp(options: kFirebaseWebOptions);
      } else {
        await Firebase.initializeApp();
      }
    }),

    // Supabase. Must precede the first frame: the router's opening redirect
    // reads the restored auth session to decide between the app and login.
    _guard('Supabase init', () async {
      await Supabase.initialize(
        url: AppConstants.supabaseUrl,
        anonKey: AppConstants.supabaseAnonKey,
      );
    }),

    // Offline study (premium). Ordered within itself — the entitlement lives
    // in the store, so it cannot be read until the boxes are open. A premium
    // user opening the app in airplane mode has to find their library already
    // there, and the outbox has to be readable so work queued in a previous
    // run is not lost.
    _guard('Offline store init', () async {
      await OfflineStore.init();
      await Outbox.init();
      await OfflineAccess.restore();
      registerPracticeOutboxSenders();
    }),

    // Build identity. Read before the first frame so the version shown in
    // Settings and stamped on feedback is right on the very first screen,
    // rather than filling in a beat later.
    _guard('App update init', AppUpdateService.init),

    _guard('Connectivity init', ConnectivityService.init),

    // Referral code from a /join/:code invite. Restored before the first frame
    // so a cold start from an invite link has the code ready when the register
    // screen builds its field.
    _guard('Pending referral restore', PendingReferral.restore),
  ]);

  runApp(
    const ProviderScope(
      child: ExamSaverApp(),
    ),
  );

  // ── Post-frame init ───────────────────────────────────────────────────────
  // Deliberately not awaited before runApp. Notifications load the whole IANA
  // timezone database and then walk a chain of platform channels, and the
  // widget bridge is several more — none of which the first frame draws.
  //
  // A cold start from a tapped notification still lands on the right screen:
  // NotificationService stashes the route when no handler is bound yet and
  // bindRouteHandler replays it, so arriving after the router exists is fine.
  unawaited(_guard('Notification init', NotificationService.init));
  unawaited(_guard('Home widget init', HomeWidgetBridge.init));
}

/// Runs a startup step so that one failing initialiser cannot take the app
/// down with it — a student with a corrupt cache or no Play Services still
/// gets a usable app, minus that one feature.
Future<void> _guard(String label, Future<void> Function() step) async {
  try {
    await step();
  } catch (e) {
    debugPrint('[ExamSaver] $label failed: $e');
  }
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
    ref.watch(notificationSyncProvider);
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
  StreamSubscription<void>? _reconnectSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    EngagementService.startSession();
    _startHeartbeat();
    _bindOfflineStudy();
    // Eagerly instantiate the subscription notifier so the user's plan loads on
    // cold start. It's a lazy StateNotifierProvider whose constructor kicks off
    // the initial fetch (and listens for login) — without this read nothing
    // touches it until the subscription screen, so the plan appears unloaded
    // everywhere else until then.
    ref.read(subscriptionProvider);
    // Referral invite links. Handled here rather than in build() so the
    // cold-start link is consumed exactly once.
    DeepLinkService.init((route) => widget.router.go(route));
    // Update prompts. Deferred past the first frame so a slow or hanging check
    // cannot delay the app appearing, and so the navigator key has a context
    // to hang a dialog on.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => AppUpdateService.promptIfNeeded());
  }

  /// Keep the offline cache pointed at the right user, and flush anything they
  /// studied without a connection as soon as one returns.
  void _bindOfflineStudy() {
    ref.listenManual<User?>(
      currentUserProvider,
      (previous, next) => OfflineAccess.switchUser(next?.id),
      fireImmediately: true,
    );

    _reconnectSub = ConnectivityService.onReconnected.listen((_) {
      Outbox.drain();
      LibrarySync.run(force: true);
    });

    // A previous run may have been killed with work still queued, so drain once
    // on startup too rather than waiting for the next connectivity change.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Outbox.drain();
      LibrarySync.run();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    EngagementService.endSession();
    _stopHeartbeat();
    _reconnectSub?.cancel();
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
        // Connectivity may well have changed while the app was away.
        Outbox.drain();
        LibrarySync.run();
        // Catches a release published while the app sat in the background, and
        // re-raises the wall if the user backgrounded a forced prompt instead
        // of updating. Self-throttling — see AppUpdateService.promptIfNeeded.
        AppUpdateService.promptIfNeeded();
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
