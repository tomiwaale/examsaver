import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/constants/app_constants.dart';
import 'core/router/app_router.dart';
import 'core/services/engagement_service.dart';
import 'core/services/notification_service.dart';
import 'core/theme/app_theme.dart';
import 'features/billing/providers/subscription_provider.dart';
import 'features/challenge/providers/challenge_provider.dart';
import 'features/challenge/providers/room_invites_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ── Firebase (mobile/desktop only — not needed for web) ───────────────────
  if (!kIsWeb) {
    await Firebase.initializeApp();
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    EngagementService.startSession();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    EngagementService.endSession();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        EngagementService.startSession();
        ref.read(subscriptionProvider.notifier).fetchStatus();
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        EngagementService.endSession();
        break;
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      scaffoldMessengerKey: NotificationService.scaffoldMessengerKey,
      routerConfig: widget.router,
    );
  }
}
