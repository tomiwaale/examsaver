import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/offline/connectivity.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/utils/error_messages.dart';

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
///
/// Two copies can exist — one on this device, one in Postgres — and the newer
/// wins. That is what makes a quiz paused with no connection resumable, and it
/// is also the right answer when both exist: a draft is a position in a run,
/// and the most recent position is the true one wherever it was recorded.
///
/// Deliberately not wrapped in `offlineFallback`: null is a real answer here
/// ("no draft"), and that helper reads null from its cached path as a miss.
final quizDraftProvider =
    FutureProvider.autoDispose.family<QuizDraft?, String>((ref, studySetId) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return null;

  final local = _localDraft(studySetId);

  QuizDraft? remote;
  if (ConnectivityService.isOnline.value) {
    try {
      final row = await Supabase.instance.client
          .from('quiz_attempt_drafts')
          .select()
          .eq('user_id', userId)
          .eq('study_set_id', studySetId)
          .maybeSingle();
      ConnectivityService.reportReachable();
      if (row != null) {
        remote = QuizDraft.fromJson(Map<String, dynamic>.from(row));
      }
    } catch (e) {
      if (isNetworkError(e)) ConnectivityService.reportUnreachable();
      // Unreachable, or refused: the local copy is still worth offering.
      debugPrint('[draft] remote read failed: $e');
    }
  }

  final draft = newerDraft(local, remote);
  if (draft == null) return null;

  if (DateTime.now().difference(draft.updatedAt) > _draftMaxAge) {
    await deleteQuizDraft(studySetId);
    return null;
  }
  return draft;
});

QuizDraft? _localDraft(String studySetId) {
  final row = OfflineStore.draft(studySetId);
  if (row == null) return null;
  try {
    return QuizDraft.fromJson(row);
  } catch (_) {
    return null; // written by an older build — treat as no draft
  }
}

/// Pick between the device's draft and the server's.
///
/// Whichever was written last wins. A draft is a position in a run, not a
/// record of one, so the freshest position is the true one wherever it was
/// recorded — including when that is the phone, which is exactly the case a
/// quiz paused with no connection produces.
QuizDraft? newerDraft(QuizDraft? a, QuizDraft? b) {
  if (a == null) return b;
  if (b == null) return a;
  return a.updatedAt.isAfter(b.updatedAt) ? a : b;
}

/// Persist in-progress state. Called after every answer, so failures are
/// swallowed — losing one checkpoint must never interrupt the quiz.
///
/// The device is written first and unconditionally. The server write is the
/// one that can fail, and when it does the local checkpoint is the only thing
/// standing between a paused offline run and losing the user's place.
Future<void> saveQuizDraft({
  required String studySetId,
  required String setType,
  required int currentIndex,
  required int totalQuestions,
  required Map<String, dynamic> state,
  required int elapsedSeconds,
}) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return;

  final row = {
    'user_id': userId,
    'study_set_id': studySetId,
    'set_type': setType,
    'current_index': currentIndex,
    'total_questions': totalQuestions,
    'state': state,
    'elapsed_seconds': elapsedSeconds,
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  };

  try {
    await OfflineStore.putDraft(studySetId, row);
  } catch (e) {
    debugPrint('[draft] local checkpoint failed: $e');
  }

  // Not queued through the outbox. A draft is a position, not a record: only
  // the latest matters, it expires in a week, and replaying a stale one would
  // move the user backwards. The next answer writes the newer position anyway,
  // and reconnecting mid-run resumes from whichever copy is ahead.
  if (!ConnectivityService.isOnline.value) return;
  try {
    await Supabase.instance.client
        .from('quiz_attempt_drafts')
        .upsert(row, onConflict: 'user_id,study_set_id');
  } catch (_) {
    // Best-effort checkpoint; the next answer will try again.
  }
}

/// Remove the draft — after finishing the quiz or choosing "Start over".
///
/// The local copy goes first and always: if only the server delete succeeded,
/// a finished quiz would still offer to resume from the device.
Future<void> deleteQuizDraft(String studySetId) async {
  await OfflineStore.removeDraft(studySetId);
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
