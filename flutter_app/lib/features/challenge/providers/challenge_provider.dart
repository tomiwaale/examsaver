import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../../core/services/notification_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/challenge_models.dart';

const _sessionSelect =
    '*, challenger:challenger_id(display_name), opponent:opponent_id(display_name)';

class ChallengeState {
  final ChallengeSession? session;
  final List<ChallengeQuestion> questions;
  final Map<String, ChallengeAnswer> myAnswers;
  final Map<String, ChallengeAnswer> opponentAnswers;
  final bool loading;
  final String? error;

  const ChallengeState({
    this.session,
    this.questions = const [],
    this.myAnswers = const {},
    this.opponentAnswers = const {},
    this.loading = false,
    this.error,
  });

  ChallengeState copyWith({
    ChallengeSession? session,
    List<ChallengeQuestion>? questions,
    Map<String, ChallengeAnswer>? myAnswers,
    Map<String, ChallengeAnswer>? opponentAnswers,
    bool? loading,
    String? error,
    bool clearError = false,
  }) {
    return ChallengeState(
      session: session ?? this.session,
      questions: questions ?? this.questions,
      myAnswers: myAnswers ?? this.myAnswers,
      opponentAnswers: opponentAnswers ?? this.opponentAnswers,
      loading: loading ?? this.loading,
      error: clearError ? null : error ?? this.error,
    );
  }

  int get myScore =>
      myAnswers.values.fold(0, (sum, answer) => sum + answer.points);
  int get opponentScore =>
      opponentAnswers.values.fold(0, (sum, answer) => sum + answer.points);
}

class ChallengeNotifier extends StateNotifier<ChallengeState> {
  ChallengeNotifier() : super(const ChallengeState());

  RealtimeChannel? _channel;

  SupabaseClient get _sb => Supabase.instance.client;

  Future<String> createSession({
    required String opponentId,
    required int questionCount,
    required int timePerQuestion,
    String? topic,
    String? materialId,
    String? materialTitle,
  }) async {
    state = state.copyWith(loading: true, clearError: true);
    String? sessionId;

    try {
      final me = _sb.auth.currentUser;
      if (me == null) {
        throw Exception('You need to be signed in to start a challenge.');
      }

      final row = await _sb
          .from('challenge_sessions')
          .insert({
            'challenger_id': me.id,
            'opponent_id': opponentId,
            'topic': topic,
            'material_id': materialId,
            'material_title': materialTitle,
            'question_count': questionCount,
            'time_per_question': timePerQuestion,
          })
          .select(_sessionSelect)
          .single();

      final session =
          ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map));
      sessionId = session.id;

      await _generateQuestions(session.id);
      await _sendChallengeNotification(session.id);

      state = state.copyWith(
        session: session,
        questions: const [],
        myAnswers: const {},
        opponentAnswers: const {},
        loading: false,
      );
      return session.id;
    } catch (e) {
      if (sessionId != null) {
        await _sb.from('challenge_sessions').delete().eq('id', sessionId);
      }
      state = state.copyWith(loading: false, error: e.toString());
      rethrow;
    }
  }

  Future<void> _generateQuestions(String sessionId) async {
    final session = _sb.auth.currentSession;
    if (session == null) {
      throw Exception('Missing auth session for challenge generation.');
    }

    final url = Uri.parse(
        '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/challenges/generate');
    final response = await BackendAuth.send(
      (token) => http
          .post(
            url,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: json.encode({'session_id': sessionId}),
          )
          .timeout(const Duration(seconds: 45)),
    );

    if (response.statusCode != 200) {
      throw Exception(
          'Failed to generate challenge questions: ${response.body}');
    }
  }

  Future<void> _sendChallengeNotification(String sessionId) async {
    try {
      final session = _sb.auth.currentSession;
      if (session == null) return;

      final url = Uri.parse(
          '${AppConstants.supabaseUrl}/functions/v1/send-challenge-notification');
      await BackendAuth.send(
        (token) => http.post(
          url,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: json.encode({'session_id': sessionId}),
        ),
      );
    } catch (_) {
      // Push delivery is best-effort. The invite still exists in-app.
    }
  }

  Future<void> loadInvite(String sessionId) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _expirePendingSessions();
      var session = await _fetchSession(sessionId);
      if (session.status == 'pending' && !session.isExpired) {
        session = await _markInviteSeen(sessionId);
      }
      state = state.copyWith(
        session: session,
        questions: const [],
        myAnswers: const {},
        opponentAnswers: const {},
        loading: false,
      );
      await unsubscribe();
      _subscribe(sessionId, includeAnswers: false);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  Future<void> watchPendingSession(String sessionId) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _expirePendingSessions();
      final results = await Future.wait([
        _fetchSession(sessionId),
        _fetchQuestions(sessionId),
      ]);

      state = state.copyWith(
        session: results[0] as ChallengeSession,
        questions: results[1] as List<ChallengeQuestion>,
        myAnswers: const {},
        opponentAnswers: const {},
        loading: false,
      );

      await unsubscribe();
      _subscribe(sessionId, includeAnswers: false);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  Future<void> loadLiveSession(String sessionId) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _expirePendingSessions();
      final results = await Future.wait([
        _fetchSession(sessionId),
        _fetchQuestions(sessionId),
        _fetchAnswers(sessionId),
      ]);

      final session = results[0] as ChallengeSession;
      final answers = results[2] as List<ChallengeAnswer>;

      state = state.copyWith(
        session: session,
        questions: results[1] as List<ChallengeQuestion>,
        myAnswers: _answersForCurrentUser(answers),
        opponentAnswers: _answersForOpponent(answers),
        loading: false,
      );

      await unsubscribe();
      _subscribe(sessionId, includeAnswers: true);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  /// Rebuilds the questions for a challenge whose send failed partway through.
  ///
  /// Generation runs after the session row is inserted, so a backend error
  /// there leaves a live invite with nothing to answer. The endpoint is
  /// idempotent (it returns the existing questions if any were written) and
  /// only accepts a pending session, so retrying is safe. The push is re-sent
  /// because the original never ran — it comes after generation.
  Future<void> retryQuestionGeneration(String sessionId) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _generateQuestions(sessionId);
      await _sendChallengeNotification(sessionId);
      final questions = await _fetchQuestions(sessionId);
      state = state.copyWith(questions: questions, loading: false);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      rethrow;
    }
  }

  Future<void> acceptChallenge(String sessionId) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _expirePendingSessions();
      final currentSession = await _fetchSession(sessionId);
      if (currentSession.isExpired || currentSession.status == 'expired') {
        throw Exception('This challenge invite has expired.');
      }
      if (currentSession.status == 'declined') {
        throw Exception('This challenge was already declined.');
      }

      // A send whose question generation failed leaves a session with no
      // questions. Flipping that to 'active' strands both players on a live
      // screen with nothing to answer and no way to finish, so refuse it while
      // the invite is still pending and can simply expire.
      final pendingQuestions = await _fetchQuestions(sessionId);
      if (pendingQuestions.isEmpty) {
        throw Exception(
          'This challenge didn\'t finish setting up. Ask '
          '${currentSession.challengerName ?? 'your friend'} to send it again.',
        );
      }

      // started_at is intentionally omitted — the DB trigger sets it to
      // NOW() (server clock) on the pending → active transition, so both
      // devices share the same authoritative start time regardless of local
      // clock differences between phones.
      final row = await _sb
          .from('challenge_sessions')
          .update({
            'status': 'active',
            'current_question_index': 0,
          })
          .eq('id', sessionId)
          .eq('status', 'pending')
          .select(_sessionSelect)
          .single();

      final session =
          ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map));

      state = state.copyWith(
        session: session,
        questions: pendingQuestions,
        myAnswers: const {},
        opponentAnswers: const {},
        loading: false,
      );
      // Subscription setup is left to loadLiveSession (called by the live
      // screen's initState). Setting one up here and then having the invite
      // screen's dispose() immediately tear it down is wasted work.
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      rethrow;
    }
  }

  Future<void> declineChallenge(String sessionId) async {
    await _sb
        .from('challenge_sessions')
        .update({'status': 'declined'})
        .eq('id', sessionId)
        .eq('status', 'pending');
  }

  /// Challenger cancels a challenge that hasn't been accepted yet. RLS lets a
  /// participant update their own session; the `pending` guard means it's a
  /// no-op if the opponent accepted or declined in the meantime.
  Future<void> cancelChallenge(String sessionId) async {
    await _sb
        .from('challenge_sessions')
        .update({'status': 'expired'})
        .eq('id', sessionId)
        .eq('status', 'pending');
  }

  Future<void> submitAnswer({
    required String sessionId,
    required ChallengeQuestion question,
    required int selectedIndex,
    required int timeTakenMs,
    required int timeLimitSeconds,
  }) async {
    final me = _sb.auth.currentUser;
    if (me == null) {
      throw Exception('You need to be signed in to answer a challenge.');
    }
    if (state.myAnswers.containsKey(question.id)) {
      return;
    }

    final isCorrect = selectedIndex == question.correctIndex;
    final points =
        ChallengeAnswer.calcPoints(isCorrect, timeTakenMs, timeLimitSeconds);

    await _sb.from('challenge_answers').insert({
      'session_id': sessionId,
      'question_id': question.id,
      'user_id': me.id,
      'selected_index': selectedIndex,
      'is_correct': isCorrect,
      'time_taken_ms': timeTakenMs,
      'points': points,
    });

    final answer = ChallengeAnswer(
      sessionId: sessionId,
      questionId: question.id,
      userId: me.id,
      selectedIndex: selectedIndex,
      isCorrect: isCorrect,
      timeTakenMs: timeTakenMs,
      points: points,
    );

    state = state.copyWith(
      myAnswers: {...state.myAnswers, question.id: answer},
    );

    await completeSessionIfFinished(sessionId);
  }

  Future<void> refreshSession(String sessionId) async {
    try {
      final session = await _fetchSession(sessionId);
      state = state.copyWith(session: session);
    } catch (_) {
      // Best-effort refresh only.
    }
  }

  Future<void> completeSessionIfFinished(String sessionId) async {
    final session = state.session;
    if (session == null ||
        session.status == 'completed' ||
        session.status == 'expired') {
      return;
    }

    final totalQuestions = state.questions.length;
    // Never complete when questions aren't loaded yet — avoids a 0-0 tie if
    // this is called before the question fetch has returned.
    if (totalQuestions == 0) return;

    final everyoneAnswered = state.myAnswers.length >= totalQuestions &&
        state.opponentAnswers.length >= totalQuestions;
    final timedOut =
        session.endAt != null && DateTime.now().toUtc().isAfter(session.endAt!);

    if (!everyoneAnswered && !timedOut) return;

    final updates = <String, dynamic>{
      'status': 'completed',
      'completed_at': DateTime.now().toUtc().toIso8601String(),
      'current_question_index': totalQuestions,
    };

    final row = await _sb
        .from('challenge_sessions')
        .update(updates)
        .eq('id', sessionId)
        .eq('status', 'active')
        .select(_sessionSelect)
        .maybeSingle();

    if (row != null) {
      state = state.copyWith(
        session:
            ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map)),
      );
    } else {
      await refreshSession(sessionId);
    }
  }

  Future<void> unsubscribe() async {
    if (_channel != null) {
      await _channel!.unsubscribe();
      _channel = null;
    }
  }

  Future<void> reset() async {
    await unsubscribe();
    state = const ChallengeState();
  }

  Future<ChallengeSession> _markInviteSeen(String sessionId) async {
    final me = _sb.auth.currentUser;
    if (me == null) {
      return _fetchSession(sessionId);
    }

    try {
      await _sb.rpc('mark_challenge_invite_seen', params: {
        'p_session_id': sessionId,
      });
    } catch (_) {
      // Fallback to the freshly fetched session below.
    }

    return _fetchSession(sessionId);
  }

  Future<void> _expirePendingSessions() async {
    try {
      await _sb.rpc('expire_challenge_sessions');
    } catch (_) {
      // If the RPC is unavailable, the client still guards using expires_at.
    }
  }

  Future<ChallengeSession> _fetchSession(String sessionId) async {
    final row = await _sb
        .from('challenge_sessions')
        .select(_sessionSelect)
        .eq('id', sessionId)
        .single();
    return ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map));
  }

  Future<List<ChallengeQuestion>> _fetchQuestions(String sessionId) async {
    final rows = await _sb
        .from('challenge_questions')
        .select()
        .eq('session_id', sessionId)
        .order('index');

    return (rows as List)
        .map((row) =>
            ChallengeQuestion.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
  }

  Future<List<ChallengeAnswer>> _fetchAnswers(String sessionId) async {
    final rows = await _sb
        .from('challenge_answers')
        .select()
        .eq('session_id', sessionId);

    return (rows as List)
        .map((row) =>
            ChallengeAnswer.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
  }

  Map<String, ChallengeAnswer> _answersForCurrentUser(
      List<ChallengeAnswer> answers) {
    final me = _sb.auth.currentUser?.id;
    return {
      for (final answer in answers)
        if (answer.userId == me) answer.questionId: answer,
    };
  }

  Map<String, ChallengeAnswer> _answersForOpponent(
      List<ChallengeAnswer> answers) {
    final me = _sb.auth.currentUser?.id;
    return {
      for (final answer in answers)
        if (answer.userId != me) answer.questionId: answer,
    };
  }

  void _subscribe(String sessionId, {required bool includeAnswers}) {
    _channel = _sb.channel('challenge:$sessionId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'challenge_sessions',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'id',
          value: sessionId,
        ),
        callback: (payload) {
          final updated = ChallengeSession.fromJson(
            Map<String, dynamic>.from(payload.newRecord),
          );
          state = state.copyWith(session: updated);
        },
      );

    if (includeAnswers) {
      _channel!.onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'challenge_answers',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'session_id',
          value: sessionId,
        ),
        callback: (payload) {
          final answer = ChallengeAnswer.fromJson(
            Map<String, dynamic>.from(payload.newRecord),
          );
          final me = _sb.auth.currentUser?.id;
          if (answer.userId == me) {
            state = state.copyWith(
              myAnswers: {...state.myAnswers, answer.questionId: answer},
            );
            return;
          }

          state = state.copyWith(
            opponentAnswers: {
              ...state.opponentAnswers,
              answer.questionId: answer,
            },
          );
        },
      );
    }

    _channel!.subscribe();
  }

  @override
  void dispose() {
    unsubscribe();
    super.dispose();
  }
}

final challengeProvider =
    StateNotifierProvider<ChallengeNotifier, ChallengeState>(
        (_) => ChallengeNotifier());

final challengeInviteSyncProvider = Provider<void>((ref) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return;

  final client = Supabase.instance.client;
  final channel = client.channel('challenge-invite-sync:${me.id}')
    ..onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'challenge_sessions',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'opponent_id',
        value: me.id,
      ),
      callback: (payload) {
        final session = ChallengeSession.fromJson(
          Map<String, dynamic>.from(payload.newRecord),
        );
        if (session.status == 'pending' && !session.isExpired) {
          unawaited(_showChallengeInviteBanner(client, session.id));
        }
        ref.invalidate(pendingChallengesProvider);
        ref.invalidate(activeChallengesProvider);
      },
    )
    ..onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'challenge_sessions',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'opponent_id',
        value: me.id,
      ),
      callback: (_) {
        ref.invalidate(pendingChallengesProvider);
        ref.invalidate(activeChallengesProvider);
      },
    )
    ..subscribe();

  ref.onDispose(() {
    unawaited(channel.unsubscribe());
  });
});

Future<void> _showChallengeInviteBanner(
  SupabaseClient client,
  String sessionId,
) async {
  ChallengeSession? session;

  try {
    final row = await client
        .from('challenge_sessions')
        .select(_sessionSelect)
        .eq('id', sessionId)
        .maybeSingle();
    if (row != null) {
      session =
          ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map));
    }
  } catch (_) {
    // If the relational fetch fails, we'll quietly skip the richer banner.
  }

  if (session == null || session.status != 'pending' || session.isExpired) {
    return;
  }

  final challengerName = session.challengerName ?? 'Someone';
  final capturedId = session.id;
  NotificationService.showInviteDialog(
    title: '$challengerName challenged you!',
    body:
        '${session.questionCount} questions on ${session.displayTopic} · ${session.timePerQuestion}s each',
    acceptLabel: 'Accept Challenge',
    declineLabel: 'Decline',
    icon: Icons.bolt_rounded,
    onAccept: () => NotificationService.navigate('/challenge/invite/$capturedId'),
    onDecline: () async {
      await client
          .from('challenge_sessions')
          .update({'status': 'declined'})
          .eq('id', capturedId);
    },
  );
}

/// Listens for outcomes on challenges the current user *sent*.
/// Shows an in-app banner when the opponent lets the invite expire or declines.
/// The FCM push (for when the app is closed) is handled by the DB trigger +
/// notify-challenge-outcome edge function.
final challengeOutcomeSyncProvider = Provider<void>((ref) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return;

  final client = Supabase.instance.client;
  final channel = client.channel('challenge-outcome-sync:${me.id}')
    ..onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'challenge_sessions',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'challenger_id',
        value: me.id,
      ),
      callback: (payload) {
        final newStatus = payload.newRecord['status'] as String?;
        final oldStatus = payload.oldRecord['status'] as String?;
        // Any status move changes whether this challenge is still resumable —
        // accepted, declined and expired all reshape the "jump back in" list.
        ref.invalidate(activeChallengesProvider);
        if (oldStatus != 'pending') return;

        final sessionId = payload.newRecord['id'] as String?;
        if (sessionId == null) return;

        if (newStatus == 'active') {
          unawaited(_showChallengeAcceptedBanner(client, sessionId));
          return;
        }

        if (newStatus != 'expired' && newStatus != 'declined') return;
        unawaited(_showChallengeOutcomeBanner(client, sessionId, newStatus!));
      },
    )
    ..subscribe();

  ref.onDispose(() {
    unawaited(channel.unsubscribe());
  });
});

Future<void> _showChallengeAcceptedBanner(
  SupabaseClient client,
  String sessionId,
) async {
  ChallengeSession? session;
  try {
    final row = await client
        .from('challenge_sessions')
        .select(_sessionSelect)
        .eq('id', sessionId)
        .maybeSingle();
    if (row != null) {
      session =
          ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map));
    }
  } catch (_) {}

  final opponentName = session?.opponentName ?? 'Your opponent';
  final topic = session?.displayTopic ?? 'the quiz';

  NotificationService.showInAppBanner(
    title: '$opponentName accepted your challenge!',
    body: 'Tap to join the "$topic" match.',
    route: '/challenge/live/$sessionId',
    icon: Icons.bolt_rounded,
  );
}

Future<void> _showChallengeOutcomeBanner(
  SupabaseClient client,
  String sessionId,
  String outcome,
) async {
  ChallengeSession? session;
  try {
    final row = await client
        .from('challenge_sessions')
        .select(_sessionSelect)
        .eq('id', sessionId)
        .maybeSingle();
    if (row != null) {
      session =
          ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map));
    }
  } catch (_) {}

  final opponentName = session?.opponentName ?? 'Your opponent';
  final topic = session?.displayTopic ?? 'the quiz';

  if (outcome == 'declined') {
    NotificationService.showInAppBanner(
      title: 'Challenge declined',
      body: '$opponentName passed on your "$topic" challenge.',
      icon: Icons.close_rounded,
    );
  } else {
    NotificationService.showInAppBanner(
      title: '⏰ Challenge timed out',
      body: '$opponentName didn\'t respond to your "$topic" challenge.',
      icon: Icons.timer_off_rounded,
    );
  }
}

final pendingChallengesProvider =
    FutureProvider<List<ChallengeSession>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final client = Supabase.instance.client;
  try {
    await client.rpc('expire_challenge_sessions');
  } catch (_) {}

  final rows = await client
      .from('challenge_sessions')
      .select(_sessionSelect)
      .eq('opponent_id', me.id)
      .eq('status', 'pending')
      .order('created_at', ascending: false);

  return (rows as List)
      .map((row) =>
          ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map)))
      .where((session) => !session.isExpired)
      .toList();
});

final unreadChallengeInviteCountProvider = FutureProvider<int>((ref) async {
  final challenges = await ref.watch(pendingChallengesProvider.future);
  return challenges.where((challenge) => !challenge.hasBeenSeen).length;
});

/// 1-on-1 challenges the user can jump back into — one they sent that is still
/// waiting on an answer, or a match already running on either side. This is the
/// re-entry path for someone who left the pending/live screen (or the app): a
/// challenge lives at a session id nothing else links to, so without this it is
/// simply lost. Mirrors [activeRoomsProvider] for quiz rooms.
///
/// Invites *received* are deliberately excluded — those already have their own
/// accept/decline card in the Social inbox via [pendingChallengesProvider], and
/// listing them here would show the same challenge twice.
final activeChallengesProvider =
    FutureProvider<List<ChallengeSession>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final client = Supabase.instance.client;
  try {
    await client.rpc('expire_challenge_sessions');
  } catch (_) {}

  final rows = await client
      .from('challenge_sessions')
      .select(_sessionSelect)
      .or('challenger_id.eq.${me.id},opponent_id.eq.${me.id}')
      .inFilter('status', ['pending', 'active'])
      .order('created_at', ascending: false);

  return filterResumableChallenges(
    (rows as List).map((row) =>
        ChallengeSession.fromJson(Map<String, dynamic>.from(row as Map))),
    userId: me.id,
    now: DateTime.now().toUtc(),
  );
});

/// The rule behind [activeChallengesProvider]: which of the user's open
/// sessions are still worth a "jump back in" card.
List<ChallengeSession> filterResumableChallenges(
  Iterable<ChallengeSession> sessions, {
  required String userId,
  required DateTime now,
}) {
  return sessions.where((session) {
    switch (session.status) {
      case 'active':
        // A running match ends on the wall clock, not on a status write: once
        // the last question's timer is up it belongs on the results screen, so
        // it is no longer something to jump back into. A match with no start
        // time (the trigger sets it on accept) has no clock to rejoin either.
        final endAt = session.endAt;
        return endAt != null && now.isBefore(endAt);
      case 'pending':
        // Invites received belong to the inbox's accept/decline card, not here.
        if (session.challengerId != userId) return false;
        final deadline = session.expiresAt;
        return deadline == null || now.isBefore(deadline);
      default:
        return false;
    }
  }).toList();
}
