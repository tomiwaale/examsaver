/// Practice writes that survive losing the network and flashcard saves that
/// should not make the learner wait for a server round trip.
///
/// Regular practice writes try the server and fall back to the device if the
/// request cannot reach it. Flashcard ratings use a local-first write-behind
/// path so moving through a deck does not wait on a server round trip.
///
/// Full offline study remains a Premium feature. An already-open flashcard
/// session can queue its small review writes on every plan; it does not cache
/// the learner's library or make unopened decks available offline.
library;

import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/offline/connectivity.dart';
import '../../../core/offline/offline_access.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/offline/outbox.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/utils/local_date.dart';
import '../providers/study_set_provider.dart';
import 'sm2.dart';

const kFlashcardReviewKind = 'flashcard_review';
const kQuizResultsKind = 'quiz_results';
const kSessionCompletionKind = 'session_completion';

const _uuid = Uuid();

// ── Flashcard review ─────────────────────────────────────────────────────────

/// Rate one flashcard, online or off, and return the schedule it earned.
///
/// Offline the schedule is computed by [computeSm2], which is a port of the
/// server's own SM-2 — so the "next review" the user is shown is the one the
/// server will independently arrive at when the queue drains, not a guess that
/// gets corrected later.
Future<FlashcardReviewResult> submitFlashcardReview({
  required String studySetId,
  required String cardId,
  required int cardIndex,
  required String rating,
}) async {
  final reviewedAt = DateTime.now();

  if (!OfflineAccess.enabled) {
    return reviewFlashcard(
      studySetId: studySetId,
      cardId: cardId,
      cardIndex: cardIndex,
      rating: rating,
    );
  }

  // One id for both the live attempt and the replay behind it. If the server
  // processed a request whose response we never saw, the queued retry carries
  // the same id and is recognised as a duplicate instead of double-counting.
  final mutationId = _uuid.v4();

  if (ConnectivityService.isOnline.value) {
    try {
      final result = await reviewFlashcard(
        studySetId: studySetId,
        cardId: cardId,
        cardIndex: cardIndex,
        rating: rating,
        reviewedAt: reviewedAt,
        localDate: localDateString(reviewedAt),
        clientMutationId: mutationId,
      );
      ConnectivityService.reportReachable();
      // Mirror the server's answer into the cache so a later offline review of
      // the same card starts from the state the server actually holds.
      await OfflineStore.putCardReview({
        'study_set_id': studySetId,
        'card_id': result.cardId,
        'card_index': result.cardIndex,
        'rating': rating,
        'reviewed_at': reviewedAt.toUtc().toIso8601String(),
        'next_review_at': result.nextReviewAt.toUtc().toIso8601String(),
        'interval_days': result.intervalDays,
        'ease_factor': result.easeFactor,
        'repetitions': result.repetitions,
      });
      return result;
    } catch (e) {
      if (!isNetworkError(e)) rethrow; // a real refusal is the user's to see
      ConnectivityService.reportUnreachable();
    }
  }

  return _reviewOffline(
    studySetId: studySetId,
    cardId: cardId,
    cardIndex: cardIndex,
    rating: rating,
    reviewedAt: reviewedAt,
    mutationId: mutationId,
  );
}

/// Save a rating locally first and let the durable outbox sync it in the
/// background. This keeps every card transition responsive without making
/// offline library access available to non-Premium plans.
Future<FlashcardReviewResult> queueFlashcardReview({
  required String studySetId,
  required String cardId,
  required int cardIndex,
  required String rating,
  required int prevRepetitions,
  required double prevEaseFactor,
  required int prevIntervalDays,
}) async {
  if (!Outbox.isReady) {
    // If local persistence failed to initialize, retain the old safe behavior:
    // don't advance until the server confirms the review.
    return submitFlashcardReview(
      studySetId: studySetId,
      cardId: cardId,
      cardIndex: cardIndex,
      rating: rating,
    );
  }

  final reviewedAt = DateTime.now();
  final next = computeSm2(
    rating: rating,
    prevRepetitions: prevRepetitions,
    prevEaseFactor: prevEaseFactor,
    prevIntervalDays: prevIntervalDays,
    now: reviewedAt,
  );
  final mutationId = _uuid.v4();

  // Keep the premium cache current. For other plans the active session carries
  // the returned schedule forward in memory; the outbox is the durable write.
  await OfflineStore.putCardReview({
    'study_set_id': studySetId,
    'card_id': cardId,
    'card_index': cardIndex,
    'rating': rating,
    'reviewed_at': next.reviewedAt.toIso8601String(),
    'next_review_at': next.nextReviewAt.toIso8601String(),
    'interval_days': next.intervalDays,
    'ease_factor': next.easeFactor,
    'repetitions': next.repetitions,
  });
  await Outbox.enqueue(
    kFlashcardReviewKind,
    {
      'study_set_id': studySetId,
      'card_id': cardId,
      'card_index': cardIndex,
      'rating': rating,
      'reviewed_at': next.reviewedAt.toIso8601String(),
      'local_date': localDateString(reviewedAt),
    },
    id: mutationId,
  );

  if (ConnectivityService.isOnline.value) {
    unawaited(Outbox.drain().catchError((_) {}));
  }

  return FlashcardReviewResult(
    cardId: cardId,
    cardIndex: cardIndex,
    intervalDays: next.intervalDays,
    easeFactor: next.easeFactor,
    repetitions: next.repetitions,
    nextReviewAt: next.nextReviewAt,
  );
}

Future<FlashcardReviewResult> _reviewOffline({
  required String studySetId,
  required String cardId,
  required int cardIndex,
  required String rating,
  required DateTime reviewedAt,
  required String mutationId,
}) async {
  final prior = OfflineStore.cardReview(studySetId, cardId);
  final next = computeSm2(
    rating: rating,
    prevRepetitions: (prior?['repetitions'] as num?)?.toInt() ?? 0,
    prevEaseFactor: (prior?['ease_factor'] as num?)?.toDouble() ?? 2.5,
    prevIntervalDays: (prior?['interval_days'] as num?)?.toInt() ?? 0,
    now: reviewedAt,
  );

  // Write through before queueing. Rating a card "again" puts it back in the
  // same session, and the second rating has to read this state — if the cache
  // lagged the queue, the repeat would be scheduled off stale numbers.
  await OfflineStore.putCardReview({
    'study_set_id': studySetId,
    'card_id': cardId,
    'card_index': cardIndex,
    'rating': rating,
    'reviewed_at': next.reviewedAt.toIso8601String(),
    'next_review_at': next.nextReviewAt.toIso8601String(),
    'interval_days': next.intervalDays,
    'ease_factor': next.easeFactor,
    'repetitions': next.repetitions,
  });

  await Outbox.enqueue(
    kFlashcardReviewKind,
    {
      'study_set_id': studySetId,
      'card_id': cardId,
      'card_index': cardIndex,
      'rating': rating,
      'reviewed_at': next.reviewedAt.toIso8601String(),
      // The calendar day the user studied, in their own timezone — this is what
      // keeps a streak intact when the queue drains two days later.
      'local_date': localDateString(reviewedAt),
    },
    id: mutationId,
  );

  return FlashcardReviewResult(
    cardId: cardId,
    cardIndex: cardIndex,
    intervalDays: next.intervalDays,
    easeFactor: next.easeFactor,
    repetitions: next.repetitions,
    nextReviewAt: next.nextReviewAt,
  );
}

// ── Quiz results ─────────────────────────────────────────────────────────────

/// Record an MCQ or fill-blank run, queueing it when there is no network.
///
/// Unlike a flashcard rating, nothing in the UI waits on the answer — the
/// result screen already has the score — so this only has to guarantee the run
/// is not lost.
Future<void> submitQuizResults({
  required String studySetId,
  required List<Map<String, dynamic>> results,
  int? durationSeconds,
}) async {
  final answeredAt = DateTime.now();

  if (!OfflineAccess.enabled) {
    return recordQuizResults(
      studySetId: studySetId,
      results: results,
      durationSeconds: durationSeconds,
    );
  }

  final mutationId = _uuid.v4();

  if (ConnectivityService.isOnline.value) {
    try {
      await recordQuizResults(
        studySetId: studySetId,
        results: results,
        durationSeconds: durationSeconds,
        answeredAt: answeredAt,
        clientMutationId: mutationId,
      );
      ConnectivityService.reportReachable();
      return;
    } catch (e) {
      if (!isNetworkError(e)) rethrow;
      ConnectivityService.reportUnreachable();
    }
  }

  await Outbox.enqueue(
    kQuizResultsKind,
    {
      'study_set_id': studySetId,
      'results': results,
      if (durationSeconds != null) 'duration_seconds': durationSeconds,
      'answered_at': answeredAt.toUtc().toIso8601String(),
      'local_date': localDateString(answeredAt),
    },
    id: mutationId,
  );
}

// ── Session completion (streak, XP, activity feed) ───────────────────────────

/// Credit the streak, the XP and the activity feed for a finished session.
///
/// One call, not three. The session screens used to fire `update_streak`,
/// `award_xp` and `log_activity` in sequence ahead of recording the results,
/// which meant the first failure took the whole completion down with it — and
/// with no network the first one always fails. Recording the results is now
/// independent of this, and this is a single RPC that either applies all three
/// or none.
Future<void> submitSessionCompletion({
  required int xp,
  required String activityType,
  required Map<String, dynamic> activityMetadata,
}) async {
  final finishedAt = DateTime.now();
  final payload = <String, dynamic>{
    // The device's calendar day, so a session finished offline on Friday still
    // counts for Friday when the queue drains on Sunday.
    'local_date': localDateString(finishedAt),
    'xp': xp,
    'activity_type': activityType,
    'activity_metadata': activityMetadata,
  };

  if (!OfflineAccess.enabled) {
    await _applySessionCompletion(payload, null);
    return;
  }

  final mutationId = _uuid.v4();

  if (ConnectivityService.isOnline.value) {
    try {
      await _applySessionCompletion(payload, mutationId);
      ConnectivityService.reportReachable();
      return;
    } catch (e) {
      if (!isNetworkError(e)) rethrow;
      ConnectivityService.reportUnreachable();
    }
  }

  await Outbox.enqueue(kSessionCompletionKind, payload, id: mutationId);
}

Future<void> _applySessionCompletion(
  Map<String, dynamic> payload,
  String? mutationId,
) =>
    Supabase.instance.client.rpc('apply_session_completion', params: {
      'p_local_date': payload['local_date'],
      'p_xp': payload['xp'],
      'p_activity_type': payload['activity_type'],
      'p_activity_metadata': payload['activity_metadata'],
      'p_client_mutation_id': mutationId,
    });

// ── Replay ───────────────────────────────────────────────────────────────────

/// Teach the outbox how to send the two practice mutations. Called once at
/// startup, before the first drain.
void registerPracticeOutboxSenders() {
  Outbox.register(kFlashcardReviewKind, (payload) async {
    try {
      await reviewFlashcard(
        studySetId: payload['study_set_id'] as String,
        cardId: payload['card_id'] as String,
        cardIndex: (payload['card_index'] as num?)?.toInt() ?? 0,
        rating: payload['rating'] as String,
        reviewedAt: DateTime.tryParse(payload['reviewed_at'] as String? ?? ''),
        localDate: payload['local_date'] as String?,
        clientMutationId: payload['client_mutation_id'] as String?,
      );
      return OutboxResult.done;
    } catch (e) {
      return _classify(e, 'flashcard_review');
    }
  });

  Outbox.register(kSessionCompletionKind, (payload) async {
    try {
      // The function returns false for a mutation it has already applied, which
      // is a success from the queue's point of view — the work is done, and the
      // entry should be dropped rather than retried.
      await _applySessionCompletion(
          payload, payload['client_mutation_id'] as String?);
      return OutboxResult.done;
    } catch (e) {
      return _classify(e, 'session_completion');
    }
  });

  Outbox.register(kQuizResultsKind, (payload) async {
    try {
      await recordQuizResults(
        studySetId: payload['study_set_id'] as String,
        results: [
          for (final r in (payload['results'] as List? ?? const []))
            Map<String, dynamic>.from(r as Map),
        ],
        durationSeconds: (payload['duration_seconds'] as num?)?.toInt(),
        answeredAt: DateTime.tryParse(payload['answered_at'] as String? ?? ''),
        clientMutationId: payload['client_mutation_id'] as String?,
      );
      return OutboxResult.done;
    } catch (e) {
      return _classify(e, 'quiz_results');
    }
  });
}

/// Decide whether a failed replay is worth trying again.
///
/// The distinction that matters is "we never reached the server" versus "the
/// server heard us and said no". Only the first is retryable; the second — a
/// study set the user deleted from another device, a payload a newer backend
/// rejects — would otherwise sit at the head of the queue forever and hold
/// every review behind it hostage.
OutboxResult _classify(Object error, String kind) {
  if (isNetworkError(error)) return OutboxResult.retry;

  final s = error.toString();
  // 5xx is the server having a bad day rather than a verdict on this payload.
  if (s.contains('Server error 5')) return OutboxResult.retry;

  debugPrint('[outbox] discarding $kind — server refused: $error');
  return OutboxResult.discard;
}
