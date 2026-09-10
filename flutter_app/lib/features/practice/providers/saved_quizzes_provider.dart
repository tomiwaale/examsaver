import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/saved_quiz.dart';

/// Every quiz the user has generated, newest activity first.
final savedQuizzesProvider =
    FutureProvider.autoDispose<List<SavedQuiz>>((ref) async {
  return _fetchSavedQuizzes(materialId: null);
});

/// Saved quizzes for one material — powers the section on material detail.
final materialSavedQuizzesProvider =
    FutureProvider.autoDispose.family<List<SavedQuiz>, String>(
        (ref, materialId) async {
  return _fetchSavedQuizzes(materialId: materialId);
});

Future<List<SavedQuiz>> _fetchSavedQuizzes({required String? materialId}) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return [];

  final rows = await Supabase.instance.client.rpc(
    'get_saved_quizzes',
    params: {
      'p_user_id': userId,
      'p_material_id': materialId,
    },
  );

  return (rows as List)
      .map((r) => SavedQuiz.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
}

/// Attempt history for one saved quiz, most recent first.
final quizAttemptsProvider =
    FutureProvider.autoDispose.family<List<QuizAttempt>, String>(
        (ref, studySetId) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return [];

  final rows = await Supabase.instance.client
      .from('quiz_attempts')
      .select()
      .eq('user_id', userId)
      .eq('study_set_id', studySetId)
      .order('attempt_number', ascending: false);

  return (rows as List)
      .map((r) => QuizAttempt.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
});

/// Give a saved quiz a custom name.
Future<void> renameSavedQuiz({
  required String studySetId,
  required String title,
}) async {
  await Supabase.instance.client.from('study_sets').update({
    'title': title.trim(),
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  }).eq('id', studySetId);
}

/// Remove a quiz from the library.
///
/// Archives rather than deletes so the user's mastery and attempt history —
/// both of which reference this row — survive. RLS scopes the update to the
/// caller's own materials.
Future<void> deleteSavedQuiz(String studySetId) async {
  await Supabase.instance.client.from('study_sets').update({
    'is_archived': true,
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  }).eq('id', studySetId);
}

/// Refresh every list that could show a quiz whose state just changed.
void invalidateSavedQuizzes(WidgetRef ref, {String? materialId}) {
  ref.invalidate(savedQuizzesProvider);
  if (materialId != null && materialId.isNotEmpty) {
    ref.invalidate(materialSavedQuizzesProvider(materialId));
  }
}

/// Quizzes worth offering as "pick up where you left off", best first.
///
/// Anything never started is excluded — there is nothing to pick up. A paused
/// attempt outranks every finished one however recent, because it is the only
/// kind of row here where the user stands to lose work by forgetting it.
List<SavedQuiz> orderResumableQuizzes(List<SavedQuiz> quizzes) {
  return quizzes.where((q) => q.hasDraft || q.hasBeenAttempted).toList()
    ..sort((a, b) {
      if (a.hasDraft != b.hasDraft) return a.hasDraft ? -1 : 1;
      final at = a.lastAttemptedAt ?? a.createdAt;
      final bt = b.lastAttemptedAt ?? b.createdAt;
      return bt.compareTo(at);
    });
}
