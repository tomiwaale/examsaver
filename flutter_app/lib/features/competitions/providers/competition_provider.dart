import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/utils/error_messages.dart';
import '../models/competition_models.dart';

// ─── List provider ────────────────────────────────────────────────────────────

/// Fetches all visible competitions (published / live / ended).
///
/// Visibility is decided by RLS, not here: a student sees public competitions
/// plus any invite-only one they have joined. Pass [status] to filter
/// ('published', 'live', 'ended', or null for all).
final competitionsListProvider =
    FutureProvider.family<List<CompetitionModel>, String?>((ref, status) async {
  final sb = Supabase.instance.client;

  var query = sb
      .from('competition_summary')
      .select('*, organizations(name, logo_url)')
      .inFilter('status', status != null ? [status] : ['published', 'live', 'ended']);

  final data = await query.order('starts_at', ascending: false);

  // Merge participant counts
  final ids = (data as List).map((d) => d['id'] as String).toList();
  Map<String, int> countMap = {};
  if (ids.isNotEmpty) {
    final counts = await sb
        .from('competition_participant_counts')
        .select('competition_id, participant_count')
        .inFilter('competition_id', ids);
    for (final row in counts as List) {
      countMap[row['competition_id'] as String] =
          (row['participant_count'] as num).toInt();
    }
  }

  return data.map((d) {
    final map = Map<String, dynamic>.from(d);
    map['participant_count'] = countMap[map['id']] ?? 0;
    return CompetitionModel.fromJson(map);
  }).toList();
});

/// Identifies a competition for the detail screen, optionally with the invite
/// code the student arrived with.
typedef CompetitionRef = ({String id, String? inviteCode});

/// A single competition by id.
///
/// Goes through `get_competition` rather than the table so that a student who
/// followed an invite link can read the detail page before joining — an
/// invite-only competition is invisible to them until then.
final competitionDetailProvider =
    FutureProvider.family<CompetitionModel?, CompetitionRef>((ref, refr) async {
  final sb = Supabase.instance.client;
  final data = await sb.rpc('get_competition', params: {
    'p_competition_id': refr.id,
    'p_invite_code': refr.inviteCode,
  });
  if (data == null) return null;
  return CompetitionModel.fromJson(Map<String, dynamic>.from(data as Map));
});

/// Check if current user has joined a specific competition.
final hasJoinedProvider =
    FutureProvider.family<bool, String>((ref, competitionId) async {
  final sb = Supabase.instance.client;
  final userId = sb.auth.currentUser?.id;
  if (userId == null) return false;

  final data = await sb
      .from('competition_participants')
      .select('competition_id')
      .eq('competition_id', competitionId)
      .eq('user_id', userId)
      .maybeSingle();

  return data != null;
});

/// Fetch the current user's attempt for a competition (null if not started).
final myAttemptProvider =
    FutureProvider.family<CompetitionAttempt?, String>((ref, competitionId) async {
  final sb = Supabase.instance.client;
  final userId = sb.auth.currentUser?.id;
  if (userId == null) return null;

  final data = await sb
      .from('competition_attempts')
      .select()
      .eq('competition_id', competitionId)
      .eq('user_id', userId)
      .maybeSingle();

  if (data == null) return null;
  return CompetitionAttempt.fromJson(data);
});

// ─── Active-attempt notifier ──────────────────────────────────────────────────

class ActiveAttemptState {
  final CompetitionModel? competition;
  final List<CompetitionQuestion> questions;  // in the server's order for this student
  final CompetitionAttempt? attempt;
  final int currentIndex;
  final Map<String, int> selectedAnswers;     // questionId → selectedOption
  final Map<String, AnswerReveal> reveals;    // questionId → what the server said
  final DateTime? questionStartTime;          // when the current question was shown
  /// serverNow − deviceNow at the last RPC, so the countdown ignores a device
  /// clock that is wrong or has been set forward.
  final Duration clockOffset;
  /// When the current question stops accepting an answer. Issued by the server
  /// on every attempt/answer response and never computed on the device — the
  /// countdown shown here is only a mirror of what the server will enforce.
  final DateTime? questionDeadlineAt;
  final bool loading;
  final bool submitting;
  final String? error;

  const ActiveAttemptState({
    this.competition,
    this.questions = const [],
    this.attempt,
    this.currentIndex = 0,
    this.selectedAnswers = const {},
    this.reveals = const {},
    this.questionStartTime,
    this.clockOffset = Duration.zero,
    this.questionDeadlineAt,
    this.loading = false,
    this.submitting = false,
    this.error,
  });

  ActiveAttemptState copyWith({
    CompetitionModel? competition,
    List<CompetitionQuestion>? questions,
    CompetitionAttempt? attempt,
    int? currentIndex,
    Map<String, int>? selectedAnswers,
    Map<String, AnswerReveal>? reveals,
    DateTime? questionStartTime,
    Duration? clockOffset,
    DateTime? questionDeadlineAt,
    bool clearQuestionDeadline = false,
    bool? loading,
    bool? submitting,
    String? error,
    bool clearError = false,
  }) =>
      ActiveAttemptState(
        competition: competition ?? this.competition,
        questions: questions ?? this.questions,
        attempt: attempt ?? this.attempt,
        currentIndex: currentIndex ?? this.currentIndex,
        selectedAnswers: selectedAnswers ?? this.selectedAnswers,
        reveals: reveals ?? this.reveals,
        questionStartTime: questionStartTime ?? this.questionStartTime,
        clockOffset: clockOffset ?? this.clockOffset,
        questionDeadlineAt: clearQuestionDeadline
            ? null
            : (questionDeadlineAt ?? this.questionDeadlineAt),
        loading: loading ?? this.loading,
        submitting: submitting ?? this.submitting,
        error: clearError ? null : (error ?? this.error),
      );

  CompetitionQuestion? get currentQuestion =>
      questions.isEmpty ? null : questions[currentIndex.clamp(0, questions.length - 1)];

  bool get isLastQuestion => currentIndex >= questions.length - 1;

  /// The server's idea of "now", estimated from the device clock plus the
  /// offset measured on the last round trip.
  DateTime get serverNow => DateTime.now().toUtc().add(clockOffset);

  int get secondsRemaining {
    final deadline = attempt?.deadlineAt;
    final comp = competition;
    if (deadline == null || comp == null) return 0;
    final left = deadline.toUtc().difference(serverNow).inSeconds;
    return left.clamp(0, comp.durationSeconds);
  }

  bool get isTimeUp => attempt != null && secondsRemaining <= 0;

  /// Whether this competition puts a timer on each question.
  bool get hasQuestionTimer => attempt?.secondsPerQuestion != null;

  /// Seconds left on the current question, or null when there is no
  /// per-question timer.
  int? get questionSecondsRemaining {
    final deadline = questionDeadlineAt;
    final perQuestion = attempt?.secondsPerQuestion;
    if (deadline == null || perQuestion == null) return null;
    return deadline
        .toUtc()
        .difference(serverNow)
        .inSeconds
        .clamp(0, perQuestion);
  }

  /// True once the current question's own clock has run out. The server
  /// re-checks this before forfeiting anything, so a device clock that is fast
  /// cannot skip a question that still has time on it.
  bool get isQuestionTimeUp {
    final left = questionSecondsRemaining;
    return left != null && left <= 0;
  }

  int get answeredCount => selectedAnswers.length;
}

class ActiveAttemptNotifier extends StateNotifier<ActiveAttemptState> {
  ActiveAttemptNotifier() : super(const ActiveAttemptState());

  SupabaseClient get _sb => Supabase.instance.client;

  /// Join a competition.
  ///
  /// The insert is done by `join_competition`, which is where the invite code,
  /// eligibility domain and seat cap are actually checked — students have no
  /// direct write access to competition_participants.
  Future<void> join(String competitionId, {String? inviteCode}) async {
    await _sb.rpc('join_competition', params: {
      'p_competition_id': competitionId,
      'p_invite_code': inviteCode,
    });
  }

  /// Start (or resume) the quiz.
  ///
  /// Questions come back from the server already shuffled and without
  /// correct_option — the answer key never reaches the device ahead of time.
  Future<void> startAttempt(CompetitionModel competition) async {
    state = state.copyWith(loading: true, clearError: true);

    try {
      final payload = Map<String, dynamic>.from(
        await _sb.rpc('start_competition_attempt',
            params: {'p_competition_id': competition.id}) as Map,
      );

      final attempt = CompetitionAttempt.fromJson(
          Map<String, dynamic>.from(payload['attempt'] as Map));

      final questions = ((payload['questions'] as List?) ?? [])
          .map((q) =>
              CompetitionQuestion.fromJson(Map<String, dynamic>.from(q as Map)))
          .toList();

      if (questions.isEmpty) {
        state = state.copyWith(loading: false, error: 'No questions available');
        return;
      }

      // Rebuild the answered set from the attempt the server handed back.
      final savedAnswers = <String, int>{};
      final reveals = <String, AnswerReveal>{};
      final recorded = <String, AttemptAnswer>{};
      for (final a in attempt.answers) {
        recorded[a.questionId] = a;
        final selected = a.selectedOption;
        if (selected != null) savedAnswers[a.questionId] = selected;
      }
      // Questions already settled come back carrying their key, so a resumed
      // attempt still shows what was right on the ones already locked in — and
      // which ones were lost to the clock.
      for (final q in questions) {
        final a = recorded[q.id];
        if (a == null) continue;
        reveals[q.id] = AnswerReveal(
          isCorrect: a.isCorrect,
          selectedOption: a.selectedOption ?? -1,
          correctOption: q.correctOption,
          explanation: q.explanation,
          timedOut: a.timedOut,
        );
      }

      // A forfeited question is settled too, so resume lands on the first
      // question with no record at all rather than back on the one that ran out.
      final firstUnanswered = questions.indexWhere(
        (q) => !recorded.containsKey(q.id),
      );

      state = state.copyWith(
        competition: competition,
        questions: questions,
        attempt: attempt,
        currentIndex: firstUnanswered < 0 ? questions.length - 1 : firstUnanswered,
        selectedAnswers: savedAnswers,
        reveals: reveals,
        questionStartTime: DateTime.now(),
        clockOffset: _offsetFrom(attempt),
        questionDeadlineAt: attempt.questionDeadlineAt,
        loading: false,
      );
    } catch (e) {
      state = state.copyWith(loading: false, error: _message(e));
    }
  }

  /// Record an answer and advance to the next question.
  ///
  /// Grading happens in `submit_competition_answer`; the reveal shown to the
  /// student is whatever that returns.
  Future<void> answer(String questionId, int selectedOption) async {
    final attempt = state.attempt;
    if (attempt == null) return;
    if (state.selectedAnswers.containsKey(questionId)) return; // already answered

    final timeTakenMs = state.questionStartTime != null
        ? DateTime.now().difference(state.questionStartTime!).inMilliseconds
        : 0;

    // Lock the option immediately so it can't be tapped twice while in flight.
    state = state.copyWith(
      selectedAnswers: {...state.selectedAnswers, questionId: selectedOption},
      clearError: true,
    );

    try {
      final result = Map<String, dynamic>.from(
        await _sb.rpc('submit_competition_answer', params: {
          'p_attempt_id': attempt.id,
          'p_question_id': questionId,
          'p_selected_option': selectedOption,
          'p_time_taken_ms': timeTakenMs,
        }) as Map,
      );

      // The question's own timer had already run out when this landed. The
      // server recorded the forfeit rather than the answer; show it as lost and
      // move on with a fresh window on the next question.
      if (result['status'] == 'question_timed_out') {
        state = state.copyWith(
          reveals: {...state.reveals, questionId: AnswerReveal.fromJson(result)},
          selectedAnswers: {...state.selectedAnswers}..remove(questionId),
          questionDeadlineAt: _deadlineFrom(result),
        );
        await Future.delayed(const Duration(milliseconds: 900));
        if (!mounted) return;
        next();
        return;
      }

      // Ran past the server-side deadline: the attempt has been closed out and
      // this answer did not count.
      if (result['status'] == 'expired') {
        state = state.copyWith(
          attempt: CompetitionAttempt.fromJson(
              Map<String, dynamic>.from(result['attempt'] as Map)),
          selectedAnswers: {...state.selectedAnswers}..remove(questionId),
          submitting: false,
        );
        return;
      }

      final reveal = AnswerReveal.fromJson(result);
      state = state.copyWith(
        reveals: {...state.reveals, questionId: reveal},
        selectedAnswers: {
          ...state.selectedAnswers,
          questionId: reveal.selectedOption >= 0
              ? reveal.selectedOption
              : selectedOption,
        },
        // The next question's clock starts from the moment this answer reached
        // the server, so the server is the only thing that decides it.
        questionDeadlineAt: _deadlineFrom(result),
      );
    } catch (e) {
      // The answer was not recorded — release the option so it can be retried.
      state = state.copyWith(
        selectedAnswers: {...state.selectedAnswers}..remove(questionId),
        error: _message(e),
      );
      return;
    }

    // Advance after a short delay (so the user sees the result).
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    next();
  }

  /// Forfeit the current question because its countdown reached zero.
  ///
  /// The server re-checks the deadline and refuses if there is still time, so a
  /// device whose clock runs fast cannot skip a question early. Any failure
  /// here is deliberately silent: the student is mid-quiz, the question is
  /// already unanswerable, and the whole-attempt deadline still backstops it.
  Future<void> timeOutCurrentQuestion(String questionId) async {
    final attempt = state.attempt;
    if (attempt == null || attempt.isComplete) return;
    if (state.reveals.containsKey(questionId)) return;

    try {
      final result = Map<String, dynamic>.from(
        await _sb.rpc('submit_competition_timeout', params: {
          'p_attempt_id': attempt.id,
          'p_question_id': questionId,
        }) as Map,
      );

      if (result['status'] == 'expired') {
        state = state.copyWith(
          attempt: CompetitionAttempt.fromJson(
              Map<String, dynamic>.from(result['attempt'] as Map)),
        );
        return;
      }

      // The server says there is still time — keep counting rather than
      // forfeiting a question the student can still answer.
      if (result['status'] == 'still_open') {
        state = state.copyWith(questionDeadlineAt: _deadlineFrom(result));
        return;
      }

      state = state.copyWith(
        reveals: {
          ...state.reveals,
          questionId: AnswerReveal(
            isCorrect: false,
            selectedOption: -1,
            correctOption: (result['correct_option'] as num?)?.toInt(),
            explanation: result['explanation'] as String?,
            timedOut: true,
          ),
        },
        questionDeadlineAt: _deadlineFrom(result),
      );

      await Future.delayed(const Duration(milliseconds: 900));
      if (!mounted) return;
      next();
    } catch (_) {
      // Leave the question as it is; the next answer or the attempt deadline
      // will settle it.
    }
  }

  /// Move to the next question without changing the answer.
  void next() {
    if (state.isLastQuestion) return;
    state = state.copyWith(
      currentIndex: state.currentIndex + 1,
      questionStartTime: DateTime.now(),
    );
  }

  /// Submit the attempt (final). The score is whatever the server computes.
  Future<void> submit() async {
    if (state.submitting) return;
    state = state.copyWith(submitting: true, clearError: true);

    final attempt = state.attempt;
    if (attempt == null) {
      state = state.copyWith(submitting: false, error: 'No active attempt');
      return;
    }

    try {
      final result = Map<String, dynamic>.from(
        await _sb.rpc('submit_competition_attempt',
            params: {'p_attempt_id': attempt.id}) as Map,
      );

      final updated = CompetitionAttempt.fromJson(
          Map<String, dynamic>.from(result['attempt'] as Map));

      state = state.copyWith(
        attempt: updated,
        clockOffset: _offsetFrom(updated),
        submitting: false,
      );
    } catch (e) {
      state = state.copyWith(submitting: false, error: _message(e));
    }
  }

  void reset() => state = const ActiveAttemptState();

  /// How far the device clock is from the server's, measured on this payload.
  Duration _offsetFrom(CompetitionAttempt attempt) {
    final serverNow = attempt.serverNow;
    if (serverNow == null) return state.clockOffset;
    return serverNow.toUtc().difference(DateTime.now().toUtc());
  }

  /// The next question's deadline as the server issued it. Null on a
  /// whole-quiz competition, which leaves the per-question countdown off.
  DateTime? _deadlineFrom(Map<String, dynamic> result) {
    final raw = result['question_deadline_at'];
    if (raw is! String) return null;
    return DateTime.parse(raw);
  }

  /// Competition RPCs raise SQLSTATE X0001 with copy meant for the student
  /// ("This competition is full", "That invite code is not valid");
  /// [friendlyError] passes those through and keeps everything else generic.
  String _message(Object e) =>
      friendlyError(e, context: 'competition', action: 'save your answer');
}

final activeAttemptProvider =
    StateNotifierProvider<ActiveAttemptNotifier, ActiveAttemptState>(
  (ref) => ActiveAttemptNotifier(),
);

// ─── Code-lookup provider ─────────────────────────────────────────────────────

/// Finds a competition by its invite code (case-insensitive).
///
/// competitions.invite_code is not selectable by students any more, so this
/// resolves through a SECURITY DEFINER lookup.
final competitionByCodeProvider =
    FutureProvider.family<CompetitionModel?, String>((ref, code) async {
  final sb = Supabase.instance.client;
  final data = await sb.rpc('get_competition_by_code', params: {'p_code': code});
  if (data == null) return null;
  return CompetitionModel.fromJson(Map<String, dynamic>.from(data as Map));
});

// ─── Leaderboard provider ─────────────────────────────────────────────────────

final leaderboardProvider =
    FutureProvider.family<List<LeaderboardEntry>, String>((ref, competitionId) async {
  final sb = Supabase.instance.client;
  final data = await sb
      .from('competition_leaderboard')
      .select()
      .eq('competition_id', competitionId)
      .order('rank', ascending: true)
      .limit(50);

  return (data as List)
      .map((d) => LeaderboardEntry.fromJson(d as Map<String, dynamic>))
      .toList();
});

// ─── Realtime status watcher ──────────────────────────────────────────────────

/// Emits a value whenever any competition's status column changes.
/// Screens listen to this and invalidate [competitionsListProvider] so the
/// list refreshes automatically when an admin goes live or ends a competition.
final competitionStatusChangesProvider = StreamProvider<void>((ref) {
  final sb = Supabase.instance.client;
  final controller = StreamController<void>.broadcast();

  final channel = sb
      .channel('competition-status-changes')
      .onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'competitions',
        callback: (payload) {
          // Only propagate when the status column actually changed
          final oldStatus = payload.oldRecord['status'];
          final newStatus = payload.newRecord['status'];
          if (oldStatus != newStatus) {
            controller.add(null);
          }
        },
      )
      .subscribe();

  ref.onDispose(() {
    sb.removeChannel(channel);
    controller.close();
  });

  return controller.stream;
});
