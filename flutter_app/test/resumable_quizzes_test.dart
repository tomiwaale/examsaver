import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/features/practice/models/saved_quiz.dart';
import 'package:examsaver/features/practice/providers/saved_quizzes_provider.dart';

SavedQuiz quiz(
  String id, {
  int attempts = 0,
  int? draftIndex,
  DateTime? lastAttempted,
  DateTime? created,
}) =>
    SavedQuiz(
      id: id,
      materialId: 'm1',
      materialTitle: 'Krebs Cycle',
      type: 'mcq',
      title: id,
      difficulty: 'basic',
      usmleMode: false,
      questionCount: 10,
      createdAt: created ?? DateTime(2024, 1, 1),
      attemptCount: attempts,
      lastAttemptedAt: lastAttempted,
      draftQuestionIndex: draftIndex,
    );

void main() {
  test('drops quizzes that were never started', () {
    final out = orderResumableQuizzes([
      quiz('untouched'),
      quiz('done', attempts: 1, lastAttempted: DateTime(2024, 5, 1)),
    ]);

    expect(out.map((q) => q.id), ['done']);
  });

  test('a paused attempt outranks a more recently finished one', () {
    final out = orderResumableQuizzes([
      quiz('finished-today',
          attempts: 2, lastAttempted: DateTime(2024, 6, 10)),
      quiz('paused-last-week',
          attempts: 1, draftIndex: 3, lastAttempted: DateTime(2024, 6, 3)),
    ]);

    expect(out.first.id, 'paused-last-week');
  });

  test('otherwise orders by most recently attempted', () {
    final out = orderResumableQuizzes([
      quiz('older', attempts: 1, lastAttempted: DateTime(2024, 1, 5)),
      quiz('newest', attempts: 1, lastAttempted: DateTime(2024, 9, 9)),
      quiz('middle', attempts: 1, lastAttempted: DateTime(2024, 4, 4)),
    ]);

    expect(out.map((q) => q.id), ['newest', 'middle', 'older']);
  });

  test('several paused attempts stay ordered among themselves', () {
    final out = orderResumableQuizzes([
      quiz('paused-old',
          attempts: 1, draftIndex: 1, lastAttempted: DateTime(2024, 2, 1)),
      quiz('paused-new',
          attempts: 1, draftIndex: 2, lastAttempted: DateTime(2024, 8, 1)),
    ]);

    expect(out.map((q) => q.id), ['paused-new', 'paused-old']);
  });

  test('a draft with no attempt yet still counts as resumable', () {
    // Abandoned on the first run: attemptCount is 0, but there is a draft.
    final out = orderResumableQuizzes([quiz('first-run', draftIndex: 0)]);

    expect(out, hasLength(1));
    expect(out.single.hasDraft, isTrue);
  });

  test('falls back to createdAt when a quiz has no attempt timestamp', () {
    final out = orderResumableQuizzes([
      quiz('no-timestamp', attempts: 1, created: DateTime(2024, 7, 1)),
      quiz('older-timestamp',
          attempts: 1, lastAttempted: DateTime(2024, 3, 1)),
    ]);

    expect(out.first.id, 'no-timestamp');
  });
}
