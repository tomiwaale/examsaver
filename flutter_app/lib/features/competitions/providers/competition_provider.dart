import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/competition_models.dart';

// ─── List provider ────────────────────────────────────────────────────────────

/// Fetches all visible competitions (published / live / ended).
/// Pass [status] to filter ('published', 'live', 'ended', or null for all).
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
  final List<CompetitionQuestion> questions;  // in randomized order
  final CompetitionAttempt? attempt;
  final int currentIndex;
  final Map<String, int> selectedAnswers;     // questionId → selectedOption
  final DateTime? questionStartTime;          // when the current question was shown
  final bool loading;
  final bool submitting;
  final String? error;

  const ActiveAttemptState({
    this.competition,
    this.questions = const [],
    this.attempt,
    this.currentIndex = 0,
    this.selectedAnswers = const {},
    this.questionStartTime,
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
    DateTime? questionStartTime,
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
        questionStartTime: questionStartTime ?? this.questionStartTime,
        loading: loading ?? this.loading,
        submitting: submitting ?? this.submitting,
        error: clearError ? null : (error ?? this.error),
      );

  CompetitionQuestion? get currentQuestion =>
      questions.isEmpty ? null : questions[currentIndex.clamp(0, questions.length - 1)];

  bool get isLastQuestion => currentIndex >= questions.length - 1;

  int get secondsRemaining {
    final attempt = this.attempt;
    final comp = competition;
    if (attempt == null || comp == null) return 0;
    final elapsed = DateTime.now().toUtc()
        .difference(attempt.startedAt.toUtc())
        .inSeconds;
    return (comp.durationSeconds - elapsed).clamp(0, comp.durationSeconds);
  }

  bool get isTimeUp => secondsRemaining <= 0;

  int get answeredCount => selectedAnswers.length;
}

class ActiveAttemptNotifier extends StateNotifier<ActiveAttemptState> {
  ActiveAttemptNotifier() : super(const ActiveAttemptState());

  SupabaseClient get _sb => Supabase.instance.client;

  /// Join a competition (inserts a participant row).
  Future<void> join(String competitionId) async {
    final userId = _sb.auth.currentUser?.id;
    if (userId == null) throw Exception('Not signed in');

    await _sb.from('competition_participants').upsert({
      'competition_id': competitionId,
      'user_id': userId,
    }, onConflict: 'competition_id,user_id');
  }

  /// Start the quiz: create an attempt and load questions.
  Future<void> startAttempt(CompetitionModel competition) async {
    state = state.copyWith(loading: true, clearError: true);
    final userId = _sb.auth.currentUser?.id;
    if (userId == null) {
      state = state.copyWith(loading: false, error: 'Not signed in');
      return;
    }

    try {
      // Load questions
      final qData = await _sb
          .from('competition_questions')
          .select()
          .eq('competition_id', competition.id)
          .order('display_order', ascending: true);

      final rawQuestions = (qData as List)
          .map((q) => CompetitionQuestion.fromJson(q as Map<String, dynamic>))
          .toList();

      if (rawQuestions.isEmpty) {
        state = state.copyWith(loading: false, error: 'No questions available');
        return;
      }

      // Apply randomization
      final questions = applyRandomization(
        questions: rawQuestions,
        userId: userId,
        competitionId: competition.id,
        randomizeQuestions: competition.randomizeQuestions,
        randomizeOptions: competition.randomizeOptions,
      );

      // Create or fetch existing attempt
      final existing = await _sb
          .from('competition_attempts')
          .select()
          .eq('competition_id', competition.id)
          .eq('user_id', userId)
          .maybeSingle();

      CompetitionAttempt attempt;
      if (existing != null) {
        attempt = CompetitionAttempt.fromJson(existing);
      } else {
        final questionOrder = questions.map((q) => q.id).toList();
        final inserted = await _sb
            .from('competition_attempts')
            .insert({
              'competition_id': competition.id,
              'user_id': userId,
              'question_order': questionOrder,
              'answers': [],
              'score': 0,
              'is_complete': false,
            })
            .select()
            .single();
        attempt = CompetitionAttempt.fromJson(inserted);
      }

      // Reconstruct answer map from saved attempt
      final savedAnswers = <String, int>{};
      for (final a in attempt.answers) {
        savedAnswers[a.questionId] = a.selectedOption;
      }

      // Find the first unanswered question
      final firstUnanswered = questions.indexWhere(
        (q) => !savedAnswers.containsKey(q.id),
      );

      state = state.copyWith(
        competition: competition,
        questions: questions,
        attempt: attempt,
        currentIndex: firstUnanswered < 0 ? questions.length - 1 : firstUnanswered,
        selectedAnswers: savedAnswers,
        questionStartTime: DateTime.now(),
        loading: false,
      );
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  /// Record an answer and advance to next question.
  Future<void> answer(String questionId, int selectedOption) async {
    final current = state.currentQuestion;
    if (current == null) return;
    if (state.selectedAnswers.containsKey(questionId)) return; // already answered

    final timeTakenMs = state.questionStartTime != null
        ? DateTime.now().difference(state.questionStartTime!).inMilliseconds
        : 0;

    final newAnswers = Map<String, int>.from(state.selectedAnswers)
      ..[questionId] = selectedOption;

    state = state.copyWith(selectedAnswers: newAnswers);

    // Persist immediately
    final attempt = state.attempt;
    if (attempt != null) {
      final allAnswers = state.questions.map((q) {
        final sel = newAnswers[q.id];
        if (sel == null) return null;
        return AttemptAnswer(
          questionId: q.id,
          selectedOption: sel,
          isCorrect: sel == q.correctOption,
          timeTakenMs: q.id == questionId ? timeTakenMs : 0,
        );
      }).whereType<AttemptAnswer>().toList();

      final score = allAnswers.where((a) => a.isCorrect).length;

      try {
        await _sb
            .from('competition_attempts')
            .update({
              'answers': allAnswers.map((a) => a.toJson()).toList(),
              'score': score,
            })
            .eq('id', attempt.id);
      } catch (_) {
        // Non-fatal — answers are still in state
      }
    }

    // Advance after a short delay (so the user sees the selection)
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;

    if (!state.isLastQuestion) {
      state = state.copyWith(
        currentIndex: state.currentIndex + 1,
        questionStartTime: DateTime.now(),
      );
    }
    // If last question, stay — submit button or auto-submit handles it
  }

  /// Submit the attempt (final).
  Future<void> submit() async {
    if (state.submitting) return;
    state = state.copyWith(submitting: true, clearError: true);

    final attempt = state.attempt;
    if (attempt == null) {
      state = state.copyWith(submitting: false, error: 'No active attempt');
      return;
    }

    try {
      final allAnswers = state.questions.map((q) {
        final sel = state.selectedAnswers[q.id];
        if (sel == null) return null;
        return AttemptAnswer(
          questionId: q.id,
          selectedOption: sel,
          isCorrect: sel == q.correctOption,
          timeTakenMs: 0,
        );
      }).whereType<AttemptAnswer>().toList();

      final score = allAnswers.where((a) => a.isCorrect).length;
      final now = DateTime.now().toUtc().toIso8601String();

      final updated = await _sb
          .from('competition_attempts')
          .update({
            'answers': allAnswers.map((a) => a.toJson()).toList(),
            'score': score,
            'submitted_at': now,
            'is_complete': true,
          })
          .eq('id', attempt.id)
          .select()
          .single();

      final updatedAttempt =
          CompetitionAttempt.fromJson(updated);

      state = state.copyWith(attempt: updatedAttempt, submitting: false);
    } catch (e) {
      state = state.copyWith(submitting: false, error: e.toString());
    }
  }

  void reset() => state = const ActiveAttemptState();
}

final activeAttemptProvider =
    StateNotifierProvider<ActiveAttemptNotifier, ActiveAttemptState>(
  (ref) => ActiveAttemptNotifier(),
);

// ─── Code-lookup provider ─────────────────────────────────────────────────────

/// Finds a competition by its invite code (case-insensitive).
final competitionByCodeProvider =
    FutureProvider.family<CompetitionModel?, String>((ref, code) async {
  final sb = Supabase.instance.client;
  final data = await sb
      .from('competition_summary')
      .select('*, organizations(name, logo_url)')
      .eq('invite_code', code.toUpperCase())
      .maybeSingle();
  if (data == null) return null;
  final map = Map<String, dynamic>.from(data);
  map['participant_count'] = 0;
  return CompetitionModel.fromJson(map);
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
