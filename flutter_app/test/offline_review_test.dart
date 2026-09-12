import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:examsaver/core/offline/connectivity.dart';
import 'package:examsaver/core/offline/offline_access.dart';
import 'package:examsaver/core/offline/offline_store.dart';
import 'package:examsaver/core/offline/outbox.dart';
import 'package:examsaver/features/practice/services/offline_practice.dart';

/// Rating a card with no connection has to do three things at once: answer the
/// UI immediately, leave the device's copy of the schedule correct enough that
/// the *next* rating composes off it, and queue enough for the server to
/// reconstruct the review later.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('offline_review_test');
    Hive.init(dir.path);
    await OfflineStore.init(path: dir.path);
    await Outbox.init(path: dir.path);
    await OfflineStore.clearContent();
    await Outbox.clear();
    await OfflineAccess.update(true); // premium
    ConnectivityService.reportUnreachable();
  });

  tearDown(() async {
    ConnectivityService.reportReachable();
    await Hive.close();
    Outbox.resetForTesting();
    OfflineStore.resetForTesting();
    await dir.delete(recursive: true);
  });

  Future<void> rate(String rating) => submitFlashcardReview(
        studySetId: 'set-1',
        cardId: 'card-1',
        cardIndex: 0,
        rating: rating,
      );

  test('a first rating schedules the card without reaching the server',
      () async {
    final result = await submitFlashcardReview(
      studySetId: 'set-1',
      cardId: 'card-1',
      cardIndex: 0,
      rating: 'good',
    );

    expect(result.intervalDays, 1);
    expect(result.repetitions, 1);
    expect(result.easeFactor, closeTo(2.5, 1e-9));
  });

  test('the schedule is written to the device, not just returned', () async {
    await rate('good');

    final stored = OfflineStore.cardReview('set-1', 'card-1');
    expect(stored, isNotNull);
    expect(stored!['repetitions'], 1);
    expect(stored['interval_days'], 1);
    expect(stored['card_index'], 0);
  });

  test('consecutive ratings compose off the stored state', () async {
    await rate('good'); // reps 1
    await rate('good'); // reps 2, the fixed six-day step
    final third = await submitFlashcardReview(
      studySetId: 'set-1',
      cardId: 'card-1',
      cardIndex: 0,
      rating: 'good',
    );

    // 6 * 2.5 = 15. Reaching this at all proves each rating read the one
    // before it rather than restarting from a blank card.
    expect(third.repetitions, 3);
    expect(third.intervalDays, 15);
  });

  test('a miss inside the session resets the ladder', () async {
    await rate('good');
    await rate('good');
    final missed = await submitFlashcardReview(
      studySetId: 'set-1',
      cardId: 'card-1',
      cardIndex: 0,
      rating: 'again',
    );

    expect(missed.repetitions, 0);
    expect(missed.intervalDays, 1);
    expect(missed.easeFactor, closeTo(1.7, 1e-9));

    // And the card comes back within the session rather than tomorrow.
    final soon = missed.nextReviewAt.difference(DateTime.now().toUtc());
    expect(soon.inMinutes, lessThanOrEqualTo(1));
  });

  test('each rating queues exactly one replayable mutation', () async {
    await rate('good');
    await rate('hard');

    final queued = Outbox.pending;
    expect(queued, hasLength(2));
    expect(queued.every((e) => e.kind == kFlashcardReviewKind), isTrue);
    // Order is the order they were answered — the server replays them the same
    // way, so it arrives at the same schedule the device already showed.
    expect(queued.first.payload['rating'], 'good');
    expect(queued.last.payload['rating'], 'hard');
  });

  test('the queued payload carries what the server needs to replay it', () async {
    await rate('good');

    final payload = Outbox.pending.single.payload;
    expect(payload['study_set_id'], 'set-1');
    expect(payload['card_id'], 'card-1');
    expect(payload['rating'], 'good');
    expect(payload['client_mutation_id'], isNotEmpty);
    // When the user answered — so a review drained three days later is still
    // scheduled from the moment they studied.
    expect(DateTime.tryParse(payload['reviewed_at'] as String), isNotNull);
    // The calendar day they studied, in their own timezone — this is what keeps
    // a streak intact when the queue drains late.
    expect(payload['local_date'], matches(r'^\d{4}-\d{2}-\d{2}$'));
  });

  test('a quiz taken offline is queued whole', () async {
    await submitQuizResults(
      studySetId: 'set-2',
      results: [
        {'question_index': 0, 'is_correct': true},
        {'question_index': 1, 'is_correct': false},
      ],
      durationSeconds: 90,
    );

    final entry = Outbox.pending.single;
    expect(entry.kind, kQuizResultsKind);
    expect((entry.payload['results'] as List), hasLength(2));
    expect(entry.payload['duration_seconds'], 90);
  });

  test('finishing a quiz offline queues the streak, XP and feed line',
      () async {
    await submitSessionCompletion(
      xp: 5,
      activityType: 'quiz_completed',
      activityMetadata: {'title': 'Pharmacology', 'score': 8, 'total': 10},
    );

    final entry = Outbox.pending.single;
    expect(entry.kind, kSessionCompletionKind);
    expect(entry.payload['xp'], 5);
    expect(entry.payload['activity_type'], 'quiz_completed');
    expect((entry.payload['activity_metadata'] as Map)['score'], 8);
    // The day they studied, not the day the queue happens to drain — this is
    // what keeps an offline session from breaking a streak.
    expect(entry.payload['local_date'], matches(r'^\d{4}-\d{2}-\d{2}$'));
    expect(entry.payload['client_mutation_id'], isNotEmpty);
  });

  test('the answers are queued ahead of the streak, never behind it', () async {
    // Regression guard. These used to share one try block with the streak RPCs
    // first, so offline the streak call threw and the results were never
    // recorded at all. Order in the queue is the observable part of the fix.
    await submitQuizResults(
      studySetId: 'set-2',
      results: [
        {'question_index': 0, 'is_correct': true}
      ],
    );
    await submitSessionCompletion(
      xp: 5,
      activityType: 'quiz_completed',
      activityMetadata: const {},
    );

    expect(Outbox.pending.map((e) => e.kind).toList(),
        [kQuizResultsKind, kSessionCompletionKind]);
  });

  test('nothing is cached or queued for a plan without offline access',
      () async {
    await OfflineAccess.update(false);

    // With no entitlement the call goes straight to the network. Whether that
    // fails fast or hangs is the environment's business — what matters here is
    // that it left nothing behind on the device.
    try {
      await submitFlashcardReview(
        studySetId: 'set-1',
        cardId: 'card-1',
        cardIndex: 0,
        rating: 'good',
      );
    } catch (_) {
      // Expected with no network — and not what this test is asserting.
    }

    expect(Outbox.pending, isEmpty);
    expect(OfflineStore.cardReview('set-1', 'card-1'), isNull);
  });
}
