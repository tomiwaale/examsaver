import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Drafts written more than this long ago count as abandoned: the session
/// starts fresh and the row is discarded. Mirrors the server-side cleanup in
/// migration 059 — keep the two in sync.
const _draftMaxAge = Duration(days: 7);

/// A quiz attempt paused partway through. One per (user, quiz); finishing or
/// starting over deletes it.
class QuizDraft {
  final String studySetId;

  /// Next question the user will face on resume (0-based).
  final int currentIndex;
  final int totalQuestions;

  /// Per-type answer state — see migration 059 for the two shapes.
  final Map<String, dynamic> state;
  final int elapsedSeconds;
  final DateTime updatedAt;

  const QuizDraft({
    required this.studySetId,
    required this.currentIndex,
    required this.totalQuestions,
    required this.state,
    required this.elapsedSeconds,
    required this.updatedAt,
  });

  factory QuizDraft.fromJson(Map<String, dynamic> json) {
    return QuizDraft(
      studySetId: json['study_set_id'] as String,
      currentIndex: (json['current_index'] as num?)?.toInt() ?? 0,
      totalQuestions: (json['total_questions'] as num?)?.toInt() ?? 0,
      state: Map<String, dynamic>.from((json['state'] as Map?) ?? {}),
      elapsedSeconds: (json['elapsed_seconds'] as num?)?.toInt() ?? 0,
      updatedAt:
          DateTime.tryParse(json['updated_at'] as String? ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }

  /// MCQ: selected option index per question, null where unanswered.
  List<int?> get mcqAnswers => ((state['answers'] as List?) ?? const [])
      .map((e) => (e as num?)?.toInt())
      .toList();

  /// Fill-blank: graded correct/incorrect flags per question.
  List<bool> get fillBlankCorrect => ((state['correct'] as List?) ?? const [])
      .map((e) => e == true)
      .toList();
}

/// The resumable draft for one quiz, or null when none exists (or the stored
/// one is stale/mismatched and was discarded).
final quizDraftProvider =
    FutureProvider.autoDispose.family<QuizDraft?, String>((ref, studySetId) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return null;

  final row = await Supabase.instance.client
      .from('quiz_attempt_drafts')
      .select()
      .eq('user_id', userId)
      .eq('study_set_id', studySetId)
      .maybeSingle();
  if (row == null) return null;

  final draft = QuizDraft.fromJson(Map<String, dynamic>.from(row));
  if (DateTime.now().difference(draft.updatedAt) > _draftMaxAge) {
    await deleteQuizDraft(studySetId);
    return null;
  }
  return draft;
});

/// Persist in-progress state. Called after every answer, so failures are
/// swallowed — losing one checkpoint must never interrupt the quiz.
Future<void> saveQuizDraft({
  required String studySetId,
  required String setType,
  required int currentIndex,
  required int totalQuestions,
  required Map<String, dynamic> state,
  required int elapsedSeconds,
}) async {
  try {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;
    await Supabase.instance.client.from('quiz_attempt_drafts').upsert(
      {
        'user_id': userId,
        'study_set_id': studySetId,
        'set_type': setType,
        'current_index': currentIndex,
        'total_questions': totalQuestions,
        'state': state,
        'elapsed_seconds': elapsedSeconds,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'user_id,study_set_id',
    );
  } catch (_) {
    // Best-effort checkpoint; the next answer will try again.
  }
}

/// Remove the draft — after finishing the quiz or choosing "Start over".
Future<void> deleteQuizDraft(String studySetId) async {
  try {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;
    await Supabase.instance.client
        .from('quiz_attempt_drafts')
        .delete()
        .eq('user_id', userId)
        .eq('study_set_id', studySetId);
  } catch (_) {
    // Stale drafts also expire server-side, so a failed delete self-heals.
  }
}
