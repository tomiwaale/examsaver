import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/services/engagement_service.dart';
import '../../core/services/notification_service.dart';
import '../../features/auth/providers/auth_provider.dart';
import 'page_transitions.dart';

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
import '../../features/exam/screens/exams_screen.dart';
import '../../features/materials/screens/materials_screen.dart';
import '../../features/materials/screens/add_material_screen.dart';
import '../../features/notes/screens/note_detail_screen.dart';
import '../../features/case_scenario/models/case_models.dart';
import '../../features/case_scenario/screens/case_brief_screen.dart';
import '../../features/case_scenario/screens/case_library_screen.dart';
import '../../features/case_scenario/screens/case_present_screen.dart';
import '../../features/case_scenario/screens/case_report_screen.dart';
import '../../features/case_scenario/screens/case_session_screen.dart';
import '../../features/notes/screens/notes_list_screen.dart';
import '../../features/notes/screens/record_note_screen.dart';
import '../../features/materials/screens/material_detail_screen.dart';
import '../../features/challenge/screens/challenge_invite_screen.dart';
import '../../features/campaign/screens/campaign_screen.dart';
import '../../features/notifications/screens/notifications_screen.dart';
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
import '../../features/practice/screens/due_review_screen.dart';
import '../../features/practice/screens/flashcard_session_screen.dart';
import '../../features/practice/screens/mcq_session_screen.dart';
import '../../features/practice/screens/fill_blank_session_screen.dart';
import '../../features/practice/screens/summary_screen.dart';
import '../../features/practice/providers/study_set_provider.dart';
import '../../features/chat/screens/chat_screen.dart';
import '../../features/social/screens/social_screen.dart';
import '../../features/social/screens/user_profile_screen.dart';
import '../../features/messages/screens/chat_screen.dart';
import '../../features/messages/screens/conversations_screen.dart';
import '../../features/achievements/screens/achievements_screen.dart';
import '../../features/profile/screens/profile_screen.dart';
import '../../features/profile/screens/settings_screen.dart';
import '../../features/analytics/screens/analytics_screen.dart';
import '../../features/feedback/screens/feedback_screen.dart';
import '../../features/referrals/screens/referrals_screen.dart';
import '../../features/referrals/services/pending_referral.dart';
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

      // Referral invite link. Handled before the auth guards below, which would
      // otherwise bounce a signed-out visitor to /login and drop the code.
      if (loc.startsWith('/join/')) {
        PendingReferral.remember(state.pathParameters['code']);
        // An existing account can't be referred — show them their own invite
        // screen instead of a signup form they don't need.
        return isLoggedIn ? AppRoutes.referrals : AppRoutes.register;
      }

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
        pageBuilder: (context, state) =>
            fadeThrough(state, const SplashScreen()),
      ),

      // Referral invite link. The redirect above always fires first and sends
      // the visitor to register or referrals; this entry exists so the path
      // matches at all instead of hitting the error page.
      GoRoute(
        path: AppRoutes.join,
        redirect: (context, state) => AppRoutes.register,
      ),

      // First-run experience (post-registration)
      GoRoute(
        path: AppRoutes.firstRun,
        pageBuilder: (context, state) =>
            fadeThrough(state, const FirstRunScreen()),
      ),

      // Onboarding
      GoRoute(
        path: AppRoutes.onboardingGoal,
        pageBuilder: (context, state) =>
            fadeThrough(state, const OnboardingGoalScreen()),
      ),
      GoRoute(
        path: AppRoutes.onboardingSubject,
        pageBuilder: (context, state) =>
            fadeThrough(state, const OnboardingSubjectScreen()),
      ),

      // Auth
      GoRoute(
        path: AppRoutes.login,
        pageBuilder: (context, state) =>
            fadeThrough(state, const LoginScreen()),
      ),
      GoRoute(
        path: AppRoutes.register,
        pageBuilder: (context, state) =>
            fadeThrough(state, const RegisterScreen()),
      ),
      GoRoute(
        path: AppRoutes.phoneVerify,
        pageBuilder: (context, state) => fadeThrough(
            state,
            PhoneVerificationScreen(
              phone:
                  Uri.decodeComponent(state.uri.queryParameters['phone'] ?? ''),
            )),
      ),
      GoRoute(
        path: AppRoutes.verifyEmail,
        pageBuilder: (context, state) => fadeThrough(
            state,
            EmailVerificationScreen(
              email:
                  Uri.decodeComponent(state.uri.queryParameters['email'] ?? ''),
              autoSend: state.uri.queryParameters['resend'] == '1',
            )),
      ),
      GoRoute(
        path: AppRoutes.resetPassword,
        pageBuilder: (context, state) => fadeThrough(
            state,
            ResetPasswordScreen(
              email:
                  Uri.decodeComponent(state.uri.queryParameters['email'] ?? ''),
            )),
      ),

      // Main shell with bottom nav
      ShellRoute(
        builder: (context, state, child) => MainShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.home,
            pageBuilder: (context, state) =>
                fadeThrough(state, const HomeScreen()),
            routes: [
              GoRoute(
                path: 'exams',
                pageBuilder: (context, state) =>
                    slideForward(state, const ExamsScreen()),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.materials,
            pageBuilder: (context, state) =>
                fadeThrough(state, const MaterialsScreen()),
            routes: [
              GoRoute(
                path: 'add',
                pageBuilder: (context, state) =>
                    slideForward(state, const AddMaterialScreen()),
              ),
              // Declared before ':id' so /materials/notes is not read as a
              // material whose id happens to be "notes".
              GoRoute(
                path: 'notes',
                pageBuilder: (context, state) =>
                    slideForward(state, const NotesListScreen()),
                routes: [
                  GoRoute(
                    path: ':id',
                    pageBuilder: (context, state) => heroFade(
                        state,
                        NoteDetailScreen(
                          noteId: state.pathParameters['id']!,
                        )),
                  ),
                ],
              ),
              GoRoute(
                path: ':id',
                pageBuilder: (context, state) => heroFade(
                    state,
                    MaterialDetailScreen(
                      materialId: state.pathParameters['id']!,
                      promptProcessOnLoad:
                          state.uri.queryParameters['prompt'] == 'process',
                    )),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.practice,
            pageBuilder: (context, state) =>
                fadeThrough(state, const PracticeScreen()),
            routes: [
              GoRoute(
                path: 'saved',
                pageBuilder: (context, state) =>
                    slideForward(state, const SavedQuizzesScreen()),
              ),
              GoRoute(
                path: 'explanations',
                pageBuilder: (context, state) =>
                    slideForward(state, const SavedExplanationsScreen()),
              ),
              // Before 'flashcards/:setId' so 'review-due' is not swallowed
              // as a set id.
              GoRoute(
                path: 'review-due',
                pageBuilder: (context, state) =>
                    slideUp(state, const DueReviewScreen()),
              ),
              GoRoute(
                path: 'flashcards/:setId',
                pageBuilder: (context, state) => slideUp(
                    state,
                    FlashcardSessionScreen(
                      params: state.extra is GenerateParams
                          ? state.extra! as GenerateParams
                          : GenerateParams(
                              materialId: state.pathParameters['setId']!),
                    )),
              ),
              GoRoute(
                path: 'mcq/:setId',
                pageBuilder: (context, state) => slideUp(
                    state,
                    McqSessionScreen(
                      params: state.extra is GenerateParams
                          ? state.extra! as GenerateParams
                          : GenerateParams(
                              materialId: state.pathParameters['setId']!,
                              studySetId:
                                  state.uri.queryParameters['studySetId'],
                            ),
                    )),
              ),
              GoRoute(
                path: 'fill-blank/:setId',
                pageBuilder: (context, state) => slideUp(
                    state,
                    FillBlankSessionScreen(
                      params: state.extra is GenerateParams
                          ? state.extra! as GenerateParams
                          : GenerateParams(
                              materialId: state.pathParameters['setId']!,
                              studySetId:
                                  state.uri.queryParameters['studySetId'],
                            ),
                    )),
              ),
              GoRoute(
                path: 'summary/:setId',
                pageBuilder: (context, state) => slideUp(
                    state,
                    SummaryScreen(
                      params: state.extra is GenerateParams
                          ? state.extra! as GenerateParams
                          : GenerateParams(
                              materialId: state.pathParameters['setId']!),
                    )),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.social,
            pageBuilder: (context, state) =>
                fadeThrough(state, const SocialScreen()),
            routes: [
              GoRoute(
                path: 'user/:userId',
                pageBuilder: (context, state) => slideForward(
                    state,
                    UserProfileScreen(
                      userId: state.pathParameters['userId']!,
                    )),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.profile,
            pageBuilder: (context, state) =>
                fadeThrough(state, const ProfileScreen()),
            routes: [
              GoRoute(
                path: 'settings',
                pageBuilder: (context, state) =>
                    slideForward(state, const SettingsScreen()),
              ),
              GoRoute(
                path: 'analytics',
                pageBuilder: (context, state) =>
                    slideForward(state, const AnalyticsScreen()),
              ),
              GoRoute(
                path: 'export',
                pageBuilder: (context, state) =>
                    slideForward(state, const ExportScreen()),
              ),
              GoRoute(
                path: 'achievements',
                pageBuilder: (context, state) =>
                    slideForward(state, const AchievementsScreen()),
              ),
              GoRoute(
                path: 'feedback',
                pageBuilder: (context, state) =>
                    slideForward(state, const FeedbackScreen()),
              ),
              GoRoute(
                path: 'referrals',
                pageBuilder: (context, state) =>
                    slideForward(state, const ReferralsScreen()),
              ),
            ],
          ),
        ],
      ),

      // ── Messages (full-screen, outside bottom nav) ──────────────────────
      GoRoute(
        path: AppRoutes.recordNote,
        pageBuilder: (context, state) =>
            slideUp(state, const RecordNoteScreen()),
      ),

      // Clinical cases. The library slides forward like any other list; the
      // session itself is a slideUp takeover, because a clerking is one
      // sustained task and should feel like leaving the app behind.
      GoRoute(
        path: AppRoutes.caseLibrary,
        pageBuilder: (context, state) =>
            slideForward(state, const CaseLibraryScreen()),
      ),
      GoRoute(
        path: AppRoutes.caseBrief,
        pageBuilder: (context, state) => slideForward(
          state,
          CaseBriefScreen(
            caseId: state.pathParameters['caseId']!,
            summary: state.extra is CaseSummary
                ? state.extra! as CaseSummary
                : null,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.caseSession,
        pageBuilder: (context, state) => slideUp(
          state,
          CaseSessionScreen(sessionId: state.pathParameters['sessionId']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.casePresent,
        pageBuilder: (context, state) => slideForward(
          state,
          CasePresentScreen(sessionId: state.pathParameters['sessionId']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.caseReport,
        pageBuilder: (context, state) => slideUp(
          state,
          CaseReportScreen(sessionId: state.pathParameters['sessionId']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.messages,
        pageBuilder: (context, state) =>
            slideForward(state, const ConversationsScreen()),
      ),
      GoRoute(
        path: '/messages/:conversationId',
        pageBuilder: (context, state) => slideForward(
            state,
            DirectChatScreen(
              conversationId: state.pathParameters['conversationId']!,
              title: state.uri.queryParameters['name'] ?? 'Message',
            )),
      ),

      // ── Competitions (full-screen, outside bottom nav) ──────────────────
      GoRoute(
        path: '/competitions/code/:code',
        pageBuilder: (context, state) => slideForward(
            state,
            CompetitionCodeScreen(
              code: state.pathParameters['code']!,
            )),
      ),
      GoRoute(
        path: '/competitions/:id',
        pageBuilder: (context, state) => slideForward(
            state,
            CompetitionDetailScreen(
              competitionId: state.pathParameters['id']!,
              inviteCode: state.uri.queryParameters['code'],
            )),
      ),
      GoRoute(
        path: '/competitions/:id/live',
        pageBuilder: (context, state) => slideUp(
            state,
            CompetitionLiveScreen(
              competition: state.extra as CompetitionModel,
            )),
      ),
      GoRoute(
        path: '/competitions/:id/results',
        pageBuilder: (context, state) => slideUp(
            state,
            CompetitionResultsScreen(
              competition: state.extra as CompetitionModel,
            )),
      ),

      // Chat — full screen, outside the bottom nav shell
      GoRoute(
        path: AppRoutes.chat,
        pageBuilder: (context, state) => slideForward(
            state,
            ChatScreen(
              materialId: state.pathParameters['materialId']!,
            )),
      ),
      GoRoute(
        path: AppRoutes.notifications,
        pageBuilder: (context, state) =>
            slideForward(state, const NotificationsScreen()),
      ),
      GoRoute(
        path: AppRoutes.campaign,
        pageBuilder: (context, state) =>
            slideForward(state, const CampaignScreen()),
      ),
      GoRoute(
        path: AppRoutes.challengeSetup,
        pageBuilder: (context, state) => slideForward(
            state,
            ChallengeSetupScreen(
              opponentId: state.uri.queryParameters['opponentId'] ?? '',
              opponentName: Uri.decodeComponent(
                state.uri.queryParameters['opponentName'] ?? 'Friend',
              ),
              materialId: state.uri.queryParameters['materialId'],
              materialTitle: state.uri.queryParameters['materialTitle'] != null
                  ? Uri.decodeComponent(
                      state.uri.queryParameters['materialTitle']!)
                  : null,
            )),
      ),
      GoRoute(
        path: AppRoutes.challengeInvite,
        pageBuilder: (context, state) => slideForward(
            state,
            ChallengeInviteScreen(
              sessionId: state.pathParameters['sessionId']!,
            )),
      ),
      GoRoute(
        path: AppRoutes.challengePending,
        pageBuilder: (context, state) => slideForward(
            state,
            ChallengePendingScreen(
              sessionId: state.pathParameters['sessionId']!,
            )),
      ),
      GoRoute(
        path: AppRoutes.challengeLive,
        pageBuilder: (context, state) => slideUp(
            state,
            ChallengeLiveScreen(
              sessionId: state.pathParameters['sessionId']!,
            )),
      ),
      GoRoute(
        path: AppRoutes.challengeResult,
        pageBuilder: (context, state) => slideUp(
            state,
            ChallengeResultsScreen(
              sessionId: state.pathParameters['sessionId']!,
            )),
      ),

      // ── Multiplayer Quiz Rooms ──────────────────────────────────────────
      GoRoute(
        path: AppRoutes.roomSetup,
        pageBuilder: (context, state) => slideForward(
            state,
            RoomSetupScreen(
              materialId: state.uri.queryParameters['materialId'],
              studySetId: state.uri.queryParameters['studySetId'],
              materialTitle: state.uri.queryParameters['materialTitle'] != null
                  ? Uri.decodeComponent(
                      state.uri.queryParameters['materialTitle']!)
                  : null,
              initialInviteeId: state.uri.queryParameters['inviteeId'],
              initialInviteeName:
                  state.uri.queryParameters['inviteeName'] != null
                      ? Uri.decodeComponent(
                          state.uri.queryParameters['inviteeName']!)
                      : null,
            )),
      ),
      GoRoute(
        path: AppRoutes.roomLobby,
        pageBuilder: (context, state) => slideForward(
            state,
            RoomLobbyScreen(
              code: state.pathParameters['code']!,
              autoJoin: state.uri.queryParameters['join'] == '1',
            )),
      ),
      GoRoute(
        path: AppRoutes.roomLive,
        pageBuilder: (context, state) => slideUp(
            state,
            RoomLiveScreen(
              code: state.pathParameters['code']!,
            )),
      ),
      GoRoute(
        path: AppRoutes.roomResults,
        pageBuilder: (context, state) => slideUp(
            state,
            RoomResultsScreen(
              code: state.pathParameters['code']!,
            )),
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
  static const exams = '/home/exams';
  static const materials = '/materials';
  static const practice = '/practice';
  static const savedQuizzes = '/practice/saved';
  static const savedExplanations = '/practice/explanations';
  static const reviewDue = '/practice/review-due';
  static const social = '/social';
  static const profile = '/profile';
  static const analytics = '/profile/analytics';
  static const export = '/profile/export';
  static const achievements = '/profile/achievements';
  static const feedback = '/profile/feedback';
  static const referrals = '/profile/referrals';
  // Referral deep link. Opened from an invite (App Link / Universal Link) or
  // typed into the browser; stashes the code and forwards to register.
  static const join = '/join/:code';
  static const chat = '/chat/:materialId';
  static const notifications = '/notifications';
  static const campaign = '/campaign';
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

  // Ward round notes live under the Materials tab: _selectedIndex already
  // maps any /materials prefix to that tab, so the nav stays lit with no
  // change to MainShell.
  static const notes = '/materials/notes';
  static const noteDetail = '/materials/notes/:id';
  // One segment on purpose — it is the launcher-shortcut target and the thing
  // you would type into a support thread.
  static const recordNote = '/record';

  // Clinical case scenarios. Full-screen takeovers, outside the shell: a
  // clerking is a single sustained task and the bottom nav would invite a
  // student to wander out of a session they are being marked on.
  static const caseLibrary = '/cases';
  static const caseBrief = '/cases/:caseId/brief';
  static const caseSession = '/cases/session/:sessionId';
  static const casePresent = '/cases/session/:sessionId/present';
  static const caseReport = '/cases/report/:sessionId';

  static const messages = '/messages';
  static const messageThread = '/messages/:conversationId';
}

extension SafeBackNavigation on BuildContext {
  /// Go back, or to [fallback] when there is no page underneath.
  ///
  /// Notification taps and in-app invite banners route with `router.go()`
  /// (see `bindRouteHandler` in main.dart), which replaces the stack rather
  /// than pushing onto it. A screen opened that way has nothing to pop, so a
  /// bare `context.pop()` is a dead button — which is exactly what a user who
  /// arrived from a notification ends up tapping.
  void popOr(String fallback) => canPop() ? pop() : go(fallback);
}
