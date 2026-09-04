import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/services/engagement_service.dart';
import '../../core/services/notification_service.dart';
import '../../features/auth/providers/auth_provider.dart';

import '../../features/auth/screens/splash_screen.dart';
import '../../features/auth/screens/first_run_screen.dart';
import '../../features/auth/screens/onboarding_goal_screen.dart';
import '../../features/auth/screens/onboarding_subject_screen.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/register_screen.dart';
import '../../features/auth/screens/phone_verification_screen.dart';
import '../../features/auth/screens/email_verification_screen.dart';
import '../../features/auth/screens/reset_password_screen.dart';
import '../../features/home/screens/home_screen.dart';
import '../../features/materials/screens/materials_screen.dart';
import '../../features/materials/screens/add_material_screen.dart';
import '../../features/materials/screens/material_detail_screen.dart';
import '../../features/challenge/screens/challenge_invite_screen.dart';
import '../../features/challenge/screens/challenge_live_screen.dart';
import '../../features/challenge/screens/challenge_pending_screen.dart';
import '../../features/challenge/screens/challenge_results_screen.dart';
import '../../features/challenge/screens/challenge_setup_screen.dart';
import '../../features/challenge/screens/room_setup_screen.dart';
import '../../features/challenge/screens/room_lobby_screen.dart';
import '../../features/challenge/screens/room_live_screen.dart';
import '../../features/challenge/screens/room_results_screen.dart';
import '../../features/practice/screens/practice_screen.dart';
import '../../features/practice/screens/saved_quizzes_screen.dart';
import '../../features/practice/screens/saved_explanations_screen.dart';
import '../../features/practice/screens/flashcard_session_screen.dart';
import '../../features/practice/screens/mcq_session_screen.dart';
import '../../features/practice/screens/fill_blank_session_screen.dart';
import '../../features/practice/screens/summary_screen.dart';
import '../../features/practice/providers/study_set_provider.dart';
import '../../features/chat/screens/chat_screen.dart';
import '../../features/social/screens/social_screen.dart';
import '../../features/social/screens/user_profile_screen.dart';
import '../../features/achievements/screens/achievements_screen.dart';
import '../../features/profile/screens/profile_screen.dart';
import '../../features/profile/screens/settings_screen.dart';
import '../../features/analytics/screens/analytics_screen.dart';
import '../../features/feedback/screens/feedback_screen.dart';
import '../../features/export/screens/export_screen.dart';
import '../../features/competitions/models/competition_models.dart';
import '../../features/competitions/screens/competition_detail_screen.dart';
import '../../features/competitions/screens/competition_live_screen.dart';
import '../../features/competitions/screens/competition_results_screen.dart';
import '../../features/competitions/screens/competition_code_screen.dart';
import '../../shared/widgets/main_shell.dart';

// ---------------------------------------------------------------------------
// Router provider — plain Provider, no code generation needed
// ---------------------------------------------------------------------------
final appRouterProvider = Provider<GoRouter>((ref) {
  // Listen to auth state so the router refreshes on login/logout
  final authListenable = ValueNotifier<Object?>(null);
  ref.listen(authProvider, (_, next) {
    authListenable.value = next;
  });

  final router = GoRouter(
    navigatorKey: NotificationService.navigatorKey,
    initialLocation: AppRoutes.splash,
    debugLogDiagnostics: true,
    refreshListenable: authListenable,
    redirect: (context, state) {
      final authState = ref.read(authProvider);
      final isLoggedIn = authState.user != null;
      final loc = state.matchedLocation;

      final isAuthRoute = loc == AppRoutes.login ||
          loc == AppRoutes.register ||
          loc == AppRoutes.splash ||
          loc == AppRoutes.phoneVerify ||
          loc == AppRoutes.verifyEmail ||
          loc == AppRoutes.resetPassword ||
          loc.startsWith('/onboarding');

      // Logged-in user trying to visit auth/onboarding pages → send home
      if (isLoggedIn && isAuthRoute) {
        // Exception: a session appearing while the verify screen is open means
        // the code was just accepted. The screen navigates to first-run itself,
        // but this listener can win the race — so agree on the destination
        // rather than dropping a brand-new user straight onto the home tab.
        if (loc == AppRoutes.verifyEmail) return AppRoutes.firstRun;

        // Exception: verifying a recovery code signs the user in BEFORE the new
        // password has been written. Redirecting here would yank the form away
        // mid-reset and leave the old password in place, so stay put and let
        // the screen route once updateUser succeeds.
        if (loc == AppRoutes.resetPassword) return null;

        return AppRoutes.home;
      }

      // Guest trying to visit protected pages → send to login
      if (!isLoggedIn && !isAuthRoute) return AppRoutes.login;

      return null; // no redirect needed
    },
    routes: [
      // Splash
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),

      // First-run experience (post-registration)
      GoRoute(
        path: AppRoutes.firstRun,
        builder: (context, state) => const FirstRunScreen(),
      ),

      // Onboarding
      GoRoute(
        path: AppRoutes.onboardingGoal,
        builder: (context, state) => const OnboardingGoalScreen(),
      ),
      GoRoute(
        path: AppRoutes.onboardingSubject,
        builder: (context, state) => const OnboardingSubjectScreen(),
      ),

      // Auth
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.register,
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: AppRoutes.phoneVerify,
        builder: (context, state) => PhoneVerificationScreen(
          phone: Uri.decodeComponent(state.uri.queryParameters['phone'] ?? ''),
        ),
      ),
      GoRoute(
        path: AppRoutes.verifyEmail,
        builder: (context, state) => EmailVerificationScreen(
          email: Uri.decodeComponent(state.uri.queryParameters['email'] ?? ''),
          autoSend: state.uri.queryParameters['resend'] == '1',
        ),
      ),
      GoRoute(
        path: AppRoutes.resetPassword,
        builder: (context, state) => ResetPasswordScreen(
          email: Uri.decodeComponent(state.uri.queryParameters['email'] ?? ''),
        ),
      ),

      // Main shell with bottom nav
      ShellRoute(
        builder: (context, state, child) => MainShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.home,
            builder: (context, state) => const HomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.materials,
            builder: (context, state) => const MaterialsScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const AddMaterialScreen(),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => MaterialDetailScreen(
                  materialId: state.pathParameters['id']!,
                  promptProcessOnLoad:
                      state.uri.queryParameters['prompt'] == 'process',
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.practice,
            builder: (context, state) => const PracticeScreen(),
            routes: [
              GoRoute(
                path: 'saved',
                builder: (context, state) => const SavedQuizzesScreen(),
              ),
              GoRoute(
                path: 'explanations',
                builder: (context, state) => const SavedExplanationsScreen(),
              ),
              GoRoute(
                path: 'flashcards/:setId',
                builder: (context, state) => FlashcardSessionScreen(
                  params: state.extra is GenerateParams
                      ? state.extra! as GenerateParams
                      : GenerateParams(
                          materialId: state.pathParameters['setId']!),
                ),
              ),
              GoRoute(
                path: 'mcq/:setId',
                builder: (context, state) => McqSessionScreen(
                  params: state.extra is GenerateParams
                      ? state.extra! as GenerateParams
                      : GenerateParams(
                          materialId: state.pathParameters['setId']!,
                          studySetId: state.uri.queryParameters['studySetId'],
                        ),
                ),
              ),
              GoRoute(
                path: 'fill-blank/:setId',
                builder: (context, state) => FillBlankSessionScreen(
                  params: state.extra is GenerateParams
                      ? state.extra! as GenerateParams
                      : GenerateParams(
                          materialId: state.pathParameters['setId']!,
                          studySetId: state.uri.queryParameters['studySetId'],
                        ),
                ),
              ),
              GoRoute(
                path: 'summary/:setId',
                builder: (context, state) => SummaryScreen(
                  params: state.extra is GenerateParams
                      ? state.extra! as GenerateParams
                      : GenerateParams(
                          materialId: state.pathParameters['setId']!),
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.social,
            builder: (context, state) => const SocialScreen(),
            routes: [
              GoRoute(
                path: 'user/:userId',
                builder: (context, state) => UserProfileScreen(
                  userId: state.pathParameters['userId']!,
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.profile,
            builder: (context, state) => const ProfileScreen(),
            routes: [
              GoRoute(
                path: 'settings',
                builder: (context, state) => const SettingsScreen(),
              ),
              GoRoute(
                path: 'analytics',
                builder: (context, state) => const AnalyticsScreen(),
              ),
              GoRoute(
                path: 'export',
                builder: (context, state) => const ExportScreen(),
              ),
              GoRoute(
                path: 'achievements',
                builder: (context, state) => const AchievementsScreen(),
              ),
              GoRoute(
                path: 'feedback',
                builder: (context, state) => const FeedbackScreen(),
              ),
            ],
          ),
        ],
      ),

      // ── Competitions (full-screen, outside bottom nav) ──────────────────
      GoRoute(
        path: '/competitions/code/:code',
        builder: (context, state) => CompetitionCodeScreen(
          code: state.pathParameters['code']!,
        ),
      ),
      GoRoute(
        path: '/competitions/:id',
        builder: (context, state) => CompetitionDetailScreen(
          competitionId: state.pathParameters['id']!,
        ),
      ),
      GoRoute(
        path: '/competitions/:id/live',
        builder: (context, state) => CompetitionLiveScreen(
          competition: state.extra as CompetitionModel,
        ),
      ),
      GoRoute(
        path: '/competitions/:id/results',
        builder: (context, state) => CompetitionResultsScreen(
          competition: state.extra as CompetitionModel,
        ),
      ),

      // Chat — full screen, outside the bottom nav shell
      GoRoute(
        path: AppRoutes.chat,
        builder: (context, state) => ChatScreen(
          materialId: state.pathParameters['materialId']!,
        ),
      ),
      GoRoute(
        path: AppRoutes.challengeSetup,
        builder: (context, state) => ChallengeSetupScreen(
          opponentId: state.uri.queryParameters['opponentId'] ?? '',
          opponentName: Uri.decodeComponent(
            state.uri.queryParameters['opponentName'] ?? 'Friend',
          ),
          materialId: state.uri.queryParameters['materialId'],
          materialTitle: state.uri.queryParameters['materialTitle'] != null
              ? Uri.decodeComponent(state.uri.queryParameters['materialTitle']!)
              : null,
        ),
      ),
      GoRoute(
        path: AppRoutes.challengeInvite,
        builder: (context, state) => ChallengeInviteScreen(
          sessionId: state.pathParameters['sessionId']!,
        ),
      ),
      GoRoute(
        path: AppRoutes.challengePending,
        builder: (context, state) => ChallengePendingScreen(
          sessionId: state.pathParameters['sessionId']!,
        ),
      ),
      GoRoute(
        path: AppRoutes.challengeLive,
        builder: (context, state) => ChallengeLiveScreen(
          sessionId: state.pathParameters['sessionId']!,
        ),
      ),
      GoRoute(
        path: AppRoutes.challengeResult,
        builder: (context, state) => ChallengeResultsScreen(
          sessionId: state.pathParameters['sessionId']!,
        ),
      ),

      // ── Multiplayer Quiz Rooms ──────────────────────────────────────────
      GoRoute(
        path: AppRoutes.roomSetup,
        builder: (context, state) => RoomSetupScreen(
          materialId: state.uri.queryParameters['materialId'],
          studySetId: state.uri.queryParameters['studySetId'],
          materialTitle: state.uri.queryParameters['materialTitle'] != null
              ? Uri.decodeComponent(state.uri.queryParameters['materialTitle']!)
              : null,
          initialInviteeId: state.uri.queryParameters['inviteeId'],
          initialInviteeName: state.uri.queryParameters['inviteeName'] != null
              ? Uri.decodeComponent(state.uri.queryParameters['inviteeName']!)
              : null,
        ),
      ),
      GoRoute(
        path: AppRoutes.roomLobby,
        builder: (context, state) => RoomLobbyScreen(
          code: state.pathParameters['code']!,
          autoJoin: state.uri.queryParameters['join'] == '1',
        ),
      ),
      GoRoute(
        path: AppRoutes.roomLive,
        builder: (context, state) => RoomLiveScreen(
          code: state.pathParameters['code']!,
        ),
      ),
      GoRoute(
        path: AppRoutes.roomResults,
        builder: (context, state) => RoomResultsScreen(
          code: state.pathParameters['code']!,
        ),
      ),
    ],
  );

  // Log the feature area whenever the user navigates to a new route.
  router.routerDelegate.addListener(() {
    final loc = router.routerDelegate.currentConfiguration.uri.toString();
    final feature = EngagementService.routeToFeature(loc);
    if (feature != null) EngagementService.logFeature(feature);
  });

  ref.onDispose(router.dispose);

  return router;
});

// ---------------------------------------------------------------------------
// Route path constants
// ---------------------------------------------------------------------------
class AppRoutes {
  AppRoutes._();
  static const splash = '/';
  static const firstRun = '/first-run';
  static const onboardingGoal = '/onboarding/goal';
  static const onboardingSubject = '/onboarding/subject';
  static const login = '/login';
  static const register = '/register';
  static const phoneVerify = '/phone-verify';
  static const verifyEmail = '/verify-email';
  static const resetPassword = '/reset-password';
  static const home = '/home';
  static const materials = '/materials';
  static const practice = '/practice';
  static const savedQuizzes = '/practice/saved';
  static const savedExplanations = '/practice/explanations';
  static const social = '/social';
  static const profile = '/profile';
  static const analytics = '/profile/analytics';
  static const export = '/profile/export';
  static const achievements = '/profile/achievements';
  static const feedback = '/profile/feedback';
  static const chat = '/chat/:materialId';
  static const challengeSetup = '/challenge/setup';
  static const challengeInvite = '/challenge/invite/:sessionId';
  static const challengePending = '/challenge/pending/:sessionId';
  static const challengeLive = '/challenge/live/:sessionId';
  static const challengeResult = '/challenge/result/:sessionId';

  static const roomSetup = '/room/setup';
  static const roomLobby = '/room/lobby/:code';
  static const roomLive = '/room/live/:code';
  static const roomResults = '/room/results/:code';

  static const competitions = '/competitions';
}
