import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:math' show Random;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../../core/offline/offline_read.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/utils/explanation_text.dart';
import '../../../core/utils/local_date.dart';

// ── Generate params — passed as FutureProvider.family key ─────────────────────

class GenerateParams {
  final String materialId;
  final String? studySetId;
  final String? materialTitle;
  final String difficulty; // 'basic' | 'easy' | 'medium' | 'hard'
  final bool usmleMode;
  final int? count; // null = use server default / accept cache
  final FlashcardStudyMode flashcardMode;

  /// This session came from a typed topic that the user's own materials did
  /// not cover, so the questions are general knowledge. Carried through so
  /// the result screen can point them at uploading — a topic quiz that WAS
  /// grounded in their notes needs no such nudge.
  final bool ungroundedTopic;

  /// The required first five-question session after signup. This is carried
  /// through the MCQ session to its result screen, where first-run is only
  /// marked complete after the learner has answered every question.
  final bool isFirstSession;

  const GenerateParams({
    required this.materialId,
    this.studySetId,
    this.materialTitle,
    this.difficulty = 'basic',
    this.usmleMode = false,
    this.count,
    this.flashcardMode = FlashcardStudyMode.dueOnly,
    this.ungroundedTopic = false,
    this.isFirstSession = false,
  });

  GenerateParams copyWith({
    String? materialId,
    String? studySetId,
    String? materialTitle,
    String? difficulty,
    bool? usmleMode,
    int? count,
    bool clearCount = false,
    FlashcardStudyMode? flashcardMode,
    bool? ungroundedTopic,
    bool? isFirstSession,
  }) {
    return GenerateParams(
      materialId: materialId ?? this.materialId,
      studySetId: studySetId ?? this.studySetId,
      materialTitle: materialTitle ?? this.materialTitle,
      difficulty: difficulty ?? this.difficulty,
      usmleMode: usmleMode ?? this.usmleMode,
      count: clearCount ? null : (count ?? this.count),
      flashcardMode: flashcardMode ?? this.flashcardMode,
      ungroundedTopic: ungroundedTopic ?? this.ungroundedTopic,
      isFirstSession: isFirstSession ?? this.isFirstSession,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GenerateParams &&
      other.materialId == materialId &&
      other.studySetId == studySetId &&
      other.materialTitle == materialTitle &&
      other.difficulty == difficulty &&
      other.usmleMode == usmleMode &&
      other.count == count &&
      other.flashcardMode == flashcardMode &&
      other.ungroundedTopic == ungroundedTopic &&
      other.isFirstSession == isFirstSession;

  @override
  int get hashCode => Object.hash(
        materialId,
        studySetId,
        materialTitle,
        difficulty,
        usmleMode,
        count,
        flashcardMode,
        ungroundedTopic,
        isFirstSession,
      );
}

enum FlashcardStudyMode { dueOnly, allCards }

// ── Upgrade required exception — surfaces 402 errors to the UI ────────────────

class UpgradeRequiredException implements Exception {
  final String reason;
  final String message;
  final String requiredPlan;

  const UpgradeRequiredException({
    required this.reason,
    required this.message,
    this.requiredPlan = 'standard',
  });

  @override
  String toString() => message;
}

// ── AI busy exception — surfaces 503 (model overloaded) to the UI ─────────────

/// The backend exhausted its retries and model fallbacks because Google's
/// models were overloaded. Retryable: the same request usually works moments
/// later, so screens should offer "Try again" rather than a hard failure.
class AiBusyException implements Exception {
  final String message;
  final int retryAfterSeconds;

  const AiBusyException({
    required this.message,
    this.retryAfterSeconds = 30,
  });

  @override
  String toString() => message;
}

// ── Generation timeout ───────────────────────────────────────────────────────

/// The request outlived [_generationTimeout] with no response.
///
/// Not the same thing as a slow generation: the backend retries across a chain
/// of models and can legitimately take a couple of minutes, which is why the
/// ceiling is generous. This fires when a request is genuinely never coming
/// back, which used to leave the session screen spinning forever with no way
/// out but the close button.
class GenerationTimeoutException implements Exception {
  const GenerationTimeoutException();

  /// Matched by [friendlyError] on string, so error_messages.dart stays free
  /// of feature-layer imports.
  static const marker = 'generation-timed-out';

  @override
  String toString() => marker;
}

// ── Models ────────────────────────────────────────────────────────────────────

class McqQuestion {
  final String question;
  final List<String> options;
  final int correctIndex;
  final String? explanation;
  final String? reference;

  const McqQuestion({
    required this.question,
    required this.options,
    required this.correctIndex,
    this.explanation,
    this.reference,
  });

  factory McqQuestion.fromJson(Map<String, dynamic> j) => McqQuestion(
        question: j['question'] as String,
        options: List<String>.from(j['options'] as List),
        correctIndex: j['correct_index'] as int,
        explanation: reconcileExplanation(
          j['explanation'] as String?,
          j['correct_index'] as int,
        ),
        reference: j['reference'] as String?,
      );
}

class FillBlankItem {
  final String sentence;
  final String answer;
  final String? context;

  const FillBlankItem({
    required this.sentence,
    required this.answer,
    this.context,
  });

  factory FillBlankItem.fromJson(Map<String, dynamic> j) => FillBlankItem(
        sentence: j['sentence'] as String,
        answer: j['answer'] as String,
        context: j['context'] as String?,
      );
}

/// Wraps MCQ questions together with the study-set ID so session screens
/// can record mastery data after the quiz finishes.
class McqSession {
  final String? studySetId;
  final List<McqQuestion> questions;

  const McqSession({this.studySetId, required this.questions});
}

/// Wraps fill-blank items together with the study-set ID for mastery tracking.
class FillBlankSessionData {
  final String? studySetId;
  final List<FillBlankItem> items;

  const FillBlankSessionData({this.studySetId, required this.items});
}

class SummaryContent {
  final String content;
  final String? studySetId;

  const SummaryContent({
    required this.content,
    this.studySetId,
  });
}

/// A single flashcard enriched with its current SM-2 state from card_reviews.
class FlashcardCard {
  final String cardId;
  final int cardIndex; // index in study_sets.items[]
  final String front;
  final String back;
  final String studySetId;

  // SM-2 state (defaults = first-time values)
  final double easeFactor;
  final int intervalDays;
  final int repetitions;

  const FlashcardCard({
    required this.cardId,
    required this.cardIndex,
    required this.front,
    required this.back,
    required this.studySetId,
    this.easeFactor = 2.5,
    this.intervalDays = 0,
    this.repetitions = 0,
  });
}

class FlashcardSession {
  /// The set this deck came from, or null for a deck assembled across several
  /// sets. Only used to build a share link, which a mixed deck cannot have.
  final String? studySetId;
  final List<FlashcardCard> deck; // shuffled, due-first
  final FlashcardStudyMode studyMode;
  final int totalCards;
  final int dueCards;
  final int hiddenCards;

  const FlashcardSession({
    this.studySetId,
    required this.deck,
    required this.studyMode,
    required this.totalCards,
    required this.dueCards,
    required this.hiddenCards,
  });
}

class FlashcardReviewResult {
  final String cardId;
  final int cardIndex;
  final int intervalDays;
  final double easeFactor;
  final int repetitions;
  final DateTime nextReviewAt;

  const FlashcardReviewResult({
    required this.cardId,
    required this.cardIndex,
    required this.intervalDays,
    required this.easeFactor,
    required this.repetitions,
    required this.nextReviewAt,
  });

  factory FlashcardReviewResult.fromJson(Map<String, dynamic> j) =>
      FlashcardReviewResult(
        cardId: j['card_id'] as String,
        cardIndex: j['card_index'] as int,
        intervalDays: j['interval_days'] as int,
        easeFactor: (j['ease_factor'] as num).toDouble(),
        repetitions: j['repetitions'] as int,
        nextReviewAt: DateTime.parse(j['next_review_at'] as String),
      );
}

// ── HTTP helpers ──────────────────────────────────────────────────────────────

String get _base => '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}';

/// Ceiling for an AI generation call. Sized to clear the backend's worst
/// legitimate case — it retries across a model chain with backoff, and tops up
/// short batches in sequential rounds — so this only trips on a request that
/// has genuinely stalled, never on one that is merely slow.
const _generationTimeout = Duration(seconds: 180);

/// Ceiling for the small bookkeeping calls (review grades, quiz results),
/// which are a single database write and should never take seconds.
const _quickTimeout = Duration(seconds: 30);

Future<Map<String, dynamic>> _post(
  String path,
  Map<String, dynamic> body, {
  Duration timeout = _generationTimeout,
}) async {
  final http.Response response;
  try {
    response = await BackendAuth.send(
      (token) => http
          .post(
            Uri.parse('$_base$path'),
            headers: {
              'Content-Type': 'application/json',
              if (token.isNotEmpty) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout),
    );
  } on TimeoutException {
    throw const GenerationTimeoutException();
  }

  // Plan limit exceeded — parse the 402 and throw a typed exception
  if (response.statusCode == 402) {
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final detail = data['detail'] as Map<String, dynamic>? ?? {};
      throw UpgradeRequiredException(
        reason: detail['reason'] as String? ?? 'generic',
        message: detail['message'] as String? ?? 'Upgrade required.',
        requiredPlan: detail['required_plan'] as String? ?? 'standard',
      );
    } catch (e) {
      if (e is UpgradeRequiredException) rethrow;
      throw const UpgradeRequiredException(
          reason: 'generic', message: 'Upgrade required.');
    }
  }

  // AI capacity exhausted upstream — retryable, with copy the backend wrote
  if (response.statusCode == 503) {
    String message =
        'Our question generator is busy right now. Please try again in a moment.';
    int retryAfter = 30;
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['detail'] is String) message = data['detail'] as String;
      if (data['retry_after'] is int) retryAfter = data['retry_after'] as int;
    } catch (_) {
      // Keep the default copy — never surface a raw body.
    }
    throw AiBusyException(message: message, retryAfterSeconds: retryAfter);
  }

  if (response.statusCode != 200) {
    throw Exception('Server error ${response.statusCode}: ${response.body}');
  }
  return jsonDecode(response.body) as Map<String, dynamic>;
}

/// Send one flashcard rating to the server, which owns the schedule it
/// returns.
///
/// Prefer `submitFlashcardReview` in
/// `features/practice/services/offline_reviews.dart` for anything the user
/// triggers — it falls back to the on-device schedule when there is no network.
/// This is the raw wire call, used directly only by that wrapper and by the
/// outbox when it replays.
///
/// [reviewedAt] and [localDate] exist for replay: a review taken on a plane and
/// sent three days later must still be scheduled from the moment the user
/// answered, and must still count toward the streak for the day they studied.
/// Both default to now, which is what a live review wants.
///
/// [clientMutationId] makes the call idempotent. The backend records it and
/// refuses a repeat, so a response lost on a flaky connection can be retried
/// without crediting the XP, the streak and the review event twice.
Future<FlashcardReviewResult> reviewFlashcard({
  required String studySetId,
  required String cardId,
  required int cardIndex,
  required String rating,
  DateTime? reviewedAt,
  String? localDate,
  String? clientMutationId,
}) async {
  final data = await _post(
      '/flashcards/review',
      {
        'study_set_id': studySetId,
        'card_id': cardId,
        'card_index': cardIndex,
        'rating': rating,
        // Streak days are the device's local days, not the server's UTC ones.
        'local_date': localDate ?? localDateString(DateTime.now()),
        if (reviewedAt != null)
          'reviewed_at': reviewedAt.toUtc().toIso8601String(),
        if (clientMutationId != null) 'client_mutation_id': clientMutationId,
      },
      timeout: _quickTimeout);
  return FlashcardReviewResult.fromJson(data);
}

/// Records per-question correct/incorrect results for an MCQ or fill-blank
/// session, schedules each question for spaced re-review (same SM-2 engine
/// flashcards use), and updates the mastery latch — replaces the old direct
/// `record_quiz_results` RPC call.
///
/// [answeredAt] and [clientMutationId] serve offline replay, exactly as they do
/// for [reviewFlashcard]: the first schedules the questions from when the quiz
/// was actually taken, the second keeps a retried send from recording the
/// attempt twice.
Future<void> recordQuizResults({
  required String studySetId,
  required List<Map<String, dynamic>> results,
  int? durationSeconds,
  DateTime? answeredAt,
  String? clientMutationId,
}) async {
  await _post(
      '/quiz/results',
      {
        'study_set_id': studySetId,
        'results': results,
        if (durationSeconds != null) 'duration_seconds': durationSeconds,
        if (answeredAt != null)
          'answered_at': answeredAt.toUtc().toIso8601String(),
        if (clientMutationId != null) 'client_mutation_id': clientMutationId,
      },
      timeout: _quickTimeout);
}

/// Newest study set of [type] for a material, or null if none exists yet.
///
/// A material can now hold many sets of the same type — every generated quiz
/// is kept so the user can redo it — so this must never use `.maybeSingle()`,
/// which errors as soon as a second row exists.
Future<Map<String, dynamic>?> _latestSet(
  String materialId,
  String type, {
  String columns = 'id, items',
}) async {
  final rows = await Supabase.instance.client
      .from('study_sets')
      .select(columns)
      .eq('material_id', materialId)
      .eq('type', type)
      .eq('is_archived', false)
      .order('created_at', ascending: false)
      .limit(1);

  final list = rows as List;
  return list.isEmpty ? null : Map<String, dynamic>.from(list.first as Map);
}

Future<List<Map<String, dynamic>>> _flashcardReviewRows(
  String userId,
  String setId,
) async {
  final rows = await Supabase.instance.client
      .from('card_reviews')
      .select(
          'study_set_id, card_id, card_index, ease_factor, interval_days, repetitions, next_review_at')
      .eq('user_id', userId)
      .eq('study_set_id', setId);
  return [
    for (final row in rows as List) Map<String, dynamic>.from(row as Map),
  ];
}

// ── Study set status (which modes have cached content) ───────────────────────

class StudySetStatus {
  final bool hasMcq;
  final bool hasFlashcards;
  final bool hasFillBlank;
  final bool hasSummary;

  const StudySetStatus({
    this.hasMcq = false,
    this.hasFlashcards = false,
    this.hasFillBlank = false,
    this.hasSummary = false,
  });

  bool hasMode(String mode) => switch (mode) {
        'mcq' => hasMcq,
        'flashcards' => hasFlashcards,
        'fill-blank' => hasFillBlank,
        'summary' => hasSummary,
        _ => false,
      };
}

/// Lightweight check — fetches only the 'type' column for all study_sets of a
/// material. Auto-disposes so it always re-fetches when the practice screen
/// is re-entered after a session.
final studySetStatusProvider = FutureProvider.autoDispose
    .family<StudySetStatus, String>((ref, materialId) async {
  final rows = await Supabase.instance.client
      .from('study_sets')
      .select('type')
      .eq('material_id', materialId)
      .eq('is_archived', false);
  final types = (rows as List).map((r) => r['type'] as String).toSet();
  return StudySetStatus(
    hasMcq: types.contains('mcq'),
    hasFlashcards: types.contains('flashcard'),
    hasFillBlank: types.contains('fill_blank'),
    hasSummary: types.contains('summary'),
  );
});

// ── Due-today review, across every material ──────────────────────────────────

/// Every flashcard the SM-2 schedule says is due right now, from all of the
/// user's decks, interleaved.
///
/// Two things are deliberately NOT counted as due here:
///
///  * **MCQ and fill-blank questions.** `question_mastery` carries its own
///    `next_review_at`, and this provider used to add those rows to the total.
///    But nothing in the app can open a cross-material question review, so
///    every one of them advertised a queue with no door. They are the obvious
///    next thing to support; until then, counting them just inflates the
///    number on the Practice tab.
///
///  * **Reviews stranded by a regenerated deck.** Rating a card writes a
///    `card_reviews` row keyed by `study_set_id` + `card_id`. Regenerating the
///    deck writes a *new* set, and the old rows keep their past `next_review_at`
///    forever — permanently "due" cards that no longer exist. The home mission
///    already filters these; the Practice tab did not, which is part of why its
///    number ran ahead of Home's.
/// Assemble a due-review deck from raw `card_reviews` rows and the
/// `study_sets` they point at.
///
/// Split out from [dueReviewSessionProvider] because the rules it applies are
/// the subtle part — which reviews survive, and what a card's identity is —
/// and they are worth testing without a database in the way.
///
/// A review is dropped when its set is absent from [sets] (archived, deleted,
/// or not a flashcard set) or when its `card_id` no longer appears in that
/// set's items. The latter is the stranded case: regenerating a deck leaves
/// rows behind that stay past due forever.
List<FlashcardCard> buildDueDeck({
  required List<Map<String, dynamic>> reviews,
  required List<dynamic> sets,
}) {
  // card_id -> the card's position and content, per set. Keyed by id rather
  // than by index because a review's stored card_index goes stale as soon as
  // the deck is edited, while the id is what `card_reviews` is unique on.
  final cardsBySetId =
      <String, Map<String, ({int index, Map<String, dynamic> card})>>{};
  for (final row in sets) {
    final set = Map<String, dynamic>.from(row as Map);
    final setId = set['id'] as String;
    final items = set['items'];
    if (items is! List) continue;
    final byId = <String, ({int index, Map<String, dynamic> card})>{};
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is! Map) continue;
      final card = Map<String, dynamic>.from(item);
      final rawId = (card['id'] as String?)?.trim();
      // Same derivation as the per-material session, so both agree on which
      // cards exist and a card keeps its identity across the two entry points.
      final cardId = (rawId != null && rawId.isNotEmpty) ? rawId : '$setId:$i';
      byId[cardId] = (index: i, card: card);
    }
    cardsBySetId[setId] = byId;
  }

  final deck = <FlashcardCard>[];
  for (final review in reviews) {
    final setId = review['study_set_id'] as String?;
    final cardId = review['card_id'] as String?;
    if (setId == null || cardId == null) continue;
    final entry = cardsBySetId[setId]?[cardId];
    if (entry == null) continue; // stranded, or the set is gone

    final front = entry.card['front'];
    final back = entry.card['back'];
    if (front is! String || back is! String) continue;

    deck.add(FlashcardCard(
      cardId: cardId,
      cardIndex: entry.index,
      front: front,
      back: back,
      studySetId: setId,
      easeFactor: (review['ease_factor'] as num?)?.toDouble() ?? 2.5,
      intervalDays: (review['interval_days'] as int?) ?? 0,
      repetitions: (review['repetitions'] as int?) ?? 0,
    ));
  }
  return deck;
}

final dueReviewSessionProvider = FutureProvider<FlashcardSession>((ref) async {
  final sb = Supabase.instance.client;
  final userId = sb.auth.currentUser?.id;
  if (userId == null) return _emptyDueSession;

  return offlineFallback(
    online: () async {
      // UTC, not local: Postgres reads an offset-less timestamp as UTC, so a
      // local one would pull in cards that only fall due later today for
      // east-of-UTC users.
      final now = DateTime.now().toUtc().toIso8601String();
      final dueRows = await sb
          .from('card_reviews')
          .select(
              'study_set_id, card_id, card_index, ease_factor, interval_days, repetitions, next_review_at')
          .eq('user_id', userId)
          .lte('next_review_at', now);

      final reviews = [
        for (final row in dueRows as List) Map<String, dynamic>.from(row as Map),
      ];
      await OfflineStore.putCardReviews(reviews);
      if (reviews.isEmpty) return _emptyDueSession;

      // Only live flashcard sets. RLS already limits these to the user's own
      // materials, so a set that comes back is one they still own; anything
      // archived or deleted simply does not appear, and its reviews drop out
      // with it in the lookup below.
      final setRows = await sb
          .from('study_sets')
          .select(_setColumns)
          .inFilter('id',
              reviews.map((r) => r['study_set_id'] as String).toSet().toList())
          .eq('type', 'flashcard')
          .eq('is_archived', false);

      final sets = [
        for (final row in setRows as List) Map<String, dynamic>.from(row as Map),
      ];
      await OfflineStore.putStudySets(sets);

      return _dueSessionFrom(reviews: reviews, sets: sets);
    },
    cached: _cachedDueReviewSession,
  );
});

/// Shuffle a due deck into a session.
///
/// Shuffled rather than grouped by deck: interleaving material is what makes
/// this worth doing as one session instead of several.
FlashcardSession _dueSessionFrom({
  required List<Map<String, dynamic>> reviews,
  required List<dynamic> sets,
}) {
  final deck = buildDueDeck(reviews: reviews, sets: sets);
  deck.shuffle(Random());
  return FlashcardSession(
    deck: deck,
    studyMode: FlashcardStudyMode.dueOnly,
    totalCards: deck.length,
    dueCards: deck.length,
    hiddenCards: 0,
  );
}

/// The due deck rebuilt from the device.
///
/// Returns null — rather than an empty session — when nothing has ever been
/// cached. The difference matters: an empty session is the confident claim
/// "you have nothing to review", and making that claim out of an empty cache
/// would tell a user with reviews waiting that they were done for the day.
FlashcardSession? _cachedDueReviewSession() {
  final counts = OfflineStore.counts;
  if (counts.reviews == 0 && counts.sets == 0) return null;

  final now = DateTime.now();
  final due = [
    for (final review in OfflineStore.allCardReviews())
      if (_isDue(review, now)) review,
  ];
  if (due.isEmpty) return _emptyDueSession;

  return _dueSessionFrom(
    reviews: due,
    sets: OfflineStore.studySets(type: 'flashcard'),
  );
}

bool _isDue(Map<String, dynamic> review, DateTime now) {
  final next = DateTime.tryParse(review['next_review_at'] as String? ?? '');
  // A row with no readable schedule is treated as due: showing a card one time
  // too many is a smaller failure than silently dropping it from the rotation.
  return next == null || !next.isAfter(now);
}

const _emptyDueSession = FlashcardSession(
  deck: [],
  studyMode: FlashcardStudyMode.dueOnly,
  totalCards: 0,
  dueCards: 0,
  hiddenCards: 0,
);

/// How many cards the due-review session would actually open.
///
/// Derived from that session rather than from its own count query, so the
/// number on the Practice tab and the deck it launches can never disagree.
final dueReviewsCountProvider = FutureProvider<int>((ref) async {
  final session = await ref.watch(dueReviewSessionProvider.future);
  return session.deck.length;
});

// ── Flashcard session provider ────────────────────────────────────────────────

/// Build a deck from a set's raw `items` and whatever SM-2 state exists for it.
///
/// Pure, and shared by the live and cached paths on purpose: a deck assembled
/// from the on-device copy has to be ordered and counted exactly like one
/// assembled from the server, or the same session would look different
/// depending on whether the user had signal when they opened it.
FlashcardSession assembleFlashcardSession({
  required String setId,
  required List<dynamic> items,
  required Map<String, Map<String, dynamic>> reviewsByCardId,
  required FlashcardStudyMode studyMode,
  DateTime? now,
  Random? random,
}) {
  final at = now ?? DateTime.now();
  final rng = random ?? Random();

  final deck = <FlashcardCard>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (item is! Map) continue;
    final card = Map<String, dynamic>.from(item);
    final front = card['front'];
    final back = card['back'];
    if (front is! String || back is! String) continue;
    // Same identity rule as buildDueDeck, so a card keeps its schedule across
    // both entry points.
    final rawCardId = (card['id'] as String?)?.trim();
    final cardId =
        (rawCardId != null && rawCardId.isNotEmpty) ? rawCardId : '$setId:$i';
    final review = reviewsByCardId[cardId];
    deck.add(FlashcardCard(
      cardId: cardId,
      cardIndex: i,
      front: front,
      back: back,
      studySetId: setId,
      easeFactor: (review?['ease_factor'] as num?)?.toDouble() ?? 2.5,
      intervalDays: (review?['interval_days'] as num?)?.toInt() ?? 0,
      repetitions: (review?['repetitions'] as num?)?.toInt() ?? 0,
    ));
  }

  // Due (or never-seen) cards first, each group shuffled for variety.
  final due = <FlashcardCard>[];
  final notDue = <FlashcardCard>[];
  for (final card in deck) {
    final review = reviewsByCardId[card.cardId];
    final nextReview = review == null
        ? null
        : DateTime.tryParse(review['next_review_at'] as String? ?? '');
    if (nextReview == null || !nextReview.isAfter(at)) {
      due.add(card);
    } else {
      notDue.add(card);
    }
  }
  due.shuffle(rng);
  notDue.shuffle(rng);

  // Review mode respects the SRS schedule and drops not-due cards; "study all"
  // is an explicit request for the whole deck, so they follow the due ones.
  final studyAll = studyMode == FlashcardStudyMode.allCards;

  return FlashcardSession(
    studySetId: setId,
    deck: studyAll ? [...due, ...notDue] : due,
    studyMode: studyMode,
    totalCards: deck.length,
    dueCards: due.length,
    hiddenCards: studyAll ? 0 : notDue.length,
  );
}

/// The columns every cached set needs: enough to rebuild a session and to find
/// the set again by material without a network.
const _setColumns = 'id, material_id, type, title, items, created_at';

/// Newest cached set of [type] for a material — the offline counterpart of
/// [_latestSet].
Map<String, dynamic>? _latestCachedSet(String materialId, String type) {
  final rows = [
    for (final row in OfflineStore.studySets(type: type))
      if (row['material_id'] == materialId) row,
  ];
  if (rows.isEmpty) return null;
  rows.sort((a, b) => ((b['created_at'] as String?) ?? '')
      .compareTo((a['created_at'] as String?) ?? ''));
  return rows.first;
}

/// Rebuild a flashcard session entirely from the device, or null when this set
/// was never cached.
FlashcardSession? _cachedFlashcardSession(GenerateParams params) {
  final row = params.studySetId != null
      ? OfflineStore.studySet(params.studySetId!)
      : _latestCachedSet(params.materialId, 'flashcard');
  final setId = row?['id'];
  if (row == null || setId is! String) return null;

  final reviewsByCardId = <String, Map<String, dynamic>>{
    for (final review in OfflineStore.cardReviewsForSet(setId))
      if (review['card_id'] is String) review['card_id'] as String: review,
  };

  return assembleFlashcardSession(
    setId: setId,
    items: (row['items'] as List?) ?? const [],
    reviewsByCardId: reviewsByCardId,
    studyMode: params.flashcardMode,
  );
}

/// Loads flashcards from the existing study_set if one exists, otherwise
/// calls the backend to generate and save them. SM-2 state is always loaded
/// fresh from card_reviews. Deck is shuffled with due cards first.
///
/// With no network, a premium user gets the cached copy of the same set; a
/// set that was never cached — or a generation, which needs the server by
/// definition — still surfaces the connection error.
final flashcardSessionProvider =
    FutureProvider.family<FlashcardSession, GenerateParams>(
        (ref, params) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  final materialId = params.materialId;

  // Skip the saved set when the user explicitly chose a count, a difficulty or
  // USMLE mode — those are a request for fresh generation.
  final bool useCache =
      params.difficulty == 'basic' && !params.usmleMode && params.count == null;

  return offlineFallback(
    online: () async {
      String setId;
      List<dynamic> items;

      // Home missions and saved decks pass a set id. Its review schedule is
      // independent of loading the deck, so start both database reads
      // together instead of paying for two sequential network round trips.
      final reviewRowsFuture = userId != null && params.studySetId != null
          ? _flashcardReviewRows(userId, params.studySetId!)
          : null;

      final existing = params.studySetId != null
          ? await Supabase.instance.client
              .from('study_sets')
              .select(_setColumns)
              .eq('id', params.studySetId!)
              .maybeSingle()
          : useCache
              ? await _latestSet(materialId, 'flashcard', columns: _setColumns)
              : null;

      if (existing != null) {
        setId = existing['id'] as String;
        items = (existing['items'] as List?) ?? const [];
        await OfflineStore.putStudySet(Map<String, dynamic>.from(existing));
      } else {
        final data = await _post('/generate/flashcards', {
          'material_id': materialId,
          'difficulty': params.difficulty,
          'usmle_mode': params.usmleMode,
          if (params.count != null) 'count': params.count,
        });
        setId = data['set_id'] as String;
        items = (data['cards'] as List?) ?? const [];
        await OfflineStore.putStudySet({
          'id': setId,
          'material_id': materialId,
          'type': 'flashcard',
          'title': params.materialTitle,
          'items': items,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }

      // SM-2 state for every card in this set.
      final reviewsByCardId = <String, Map<String, dynamic>>{};
      if (userId != null) {
        final rows = await (reviewRowsFuture ??
            _flashcardReviewRows(userId, setId));
        await OfflineStore.putCardReviews(rows);
        for (final review in rows) {
          final cardId = review['card_id'] as String?;
          if (cardId != null && cardId.isNotEmpty) {
            reviewsByCardId[cardId] = review;
          }
        }
      }

      return assembleFlashcardSession(
        setId: setId,
        items: items,
        reviewsByCardId: reviewsByCardId,
        studyMode: params.flashcardMode,
      );
    },
    cached: () => _cachedFlashcardSession(params),
  );
});

// ── MCQ provider ──────────────────────────────────────────────────────────────

final mcqProvider =
    FutureProvider.family<McqSession, GenerateParams>((ref, params) async {
  if (params.studySetId != null) {
    final setId = params.studySetId!;
    return offlineFallback(
      online: () async {
        final existing = await Supabase.instance.client
            .from('study_sets')
            .select('id, material_id, type, title, items')
            .eq('id', setId)
            .maybeSingle();
        if (existing == null) {
          // Reached for both shared sets and saved-quiz redos.
          throw Exception('This quiz is no longer available.');
        }
        // Cache on the way past: a quiz the user just opened is the one they
        // are most likely to reopen without a connection.
        await OfflineStore.putStudySet(Map<String, dynamic>.from(existing));
        return McqSession(
          studySetId: setId,
          questions: _mcqsFrom(existing['items']),
        );
      },
      cached: () {
        final row = OfflineStore.studySet(setId);
        if (row == null) return null;
        return McqSession(studySetId: setId, questions: _mcqsFrom(row['items']));
      },
    );
  }

  final useCache =
      params.difficulty == 'basic' && !params.usmleMode && params.count == null;

  return offlineFallback(
    online: () async {
      // The newest saved quiz, so reopening Practice doesn't burn an AI call.
      // Older quizzes stay reachable from the saved-quizzes library.
      final existing = useCache
          ? await _latestSet(params.materialId, 'mcq', columns: _setColumns)
          : null;

      if (existing != null) {
        await OfflineStore.putStudySet(Map<String, dynamic>.from(existing));
        return McqSession(
          studySetId: existing['id'] as String?,
          questions: _mcqsFrom(existing['items']),
        );
      }

      final data = await _post('/generate/mcqs', {
        'material_id': params.materialId,
        'difficulty': params.difficulty,
        'usmle_mode': params.usmleMode,
        if (params.count != null) 'count': params.count,
      });
      final setId = data['set_id'] as String?;
      if (setId != null) {
        await OfflineStore.putStudySet(
            _freshSetRow(setId, params, 'mcq', data['questions']));
      }
      return McqSession(
        studySetId: setId,
        questions: _mcqsFrom(data['questions']),
      );
    },
    // A request for a specific count, difficulty or USMLE mode is a request to
    // generate, which needs the server. Only the plain "open my quiz" case has
    // an offline answer.
    cached: () {
      if (!useCache) return null;
      final row = _latestCachedSet(params.materialId, 'mcq');
      if (row == null) return null;
      return McqSession(
        studySetId: row['id'] as String?,
        questions: _mcqsFrom(row['items']),
      );
    },
  );
});

/// A `study_sets`-shaped row for content that was just generated, so the cache
/// holds the same fields a fetched row would.
Map<String, dynamic> _freshSetRow(
  String setId,
  GenerateParams params,
  String type,
  dynamic items,
) =>
    {
      'id': setId,
      'material_id': params.materialId,
      'type': type,
      'title': params.materialTitle,
      'items': items,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };

// ── Fill-blank provider ───────────────────────────────────────────────────────

final fillBlankProvider =
    FutureProvider.family<FillBlankSessionData, GenerateParams>(
        (ref, params) async {
  if (params.studySetId != null) {
    final setId = params.studySetId!;
    return offlineFallback(
      online: () async {
        final existing = await Supabase.instance.client
            .from('study_sets')
            .select('id, material_id, type, title, items')
            .eq('id', setId)
            .maybeSingle();
        if (existing == null) {
          // Reached for both shared sets and saved-quiz redos.
          throw Exception('This quiz is no longer available.');
        }
        await OfflineStore.putStudySet(Map<String, dynamic>.from(existing));
        return FillBlankSessionData(
          studySetId: setId,
          items: _fillBlanksFrom(existing['items']),
        );
      },
      cached: () {
        final row = OfflineStore.studySet(setId);
        if (row == null) return null;
        return FillBlankSessionData(
          studySetId: setId,
          items: _fillBlanksFrom(row['items']),
        );
      },
    );
  }

  final useCache =
      params.difficulty == 'basic' && !params.usmleMode && params.count == null;

  return offlineFallback(
    online: () async {
      final existing = useCache
          ? await _latestSet(params.materialId, 'fill_blank',
              columns: _setColumns)
          : null;

      if (existing != null) {
        await OfflineStore.putStudySet(Map<String, dynamic>.from(existing));
        return FillBlankSessionData(
          studySetId: existing['id'] as String?,
          items: _fillBlanksFrom(existing['items']),
        );
      }

      final data = await _post('/generate/fill-blank', {
        'material_id': params.materialId,
        'difficulty': params.difficulty,
        if (params.count != null) 'count': params.count,
      });
      final setId = data['set_id'] as String?;
      if (setId != null) {
        await OfflineStore.putStudySet(
            _freshSetRow(setId, params, 'fill_blank', data['questions']));
      }
      return FillBlankSessionData(
        studySetId: setId,
        items: _fillBlanksFrom(data['questions']),
      );
    },
    cached: () {
      if (!useCache) return null;
      final row = _latestCachedSet(params.materialId, 'fill_blank');
      if (row == null) return null;
      return FillBlankSessionData(
        studySetId: row['id'] as String?,
        items: _fillBlanksFrom(row['items']),
      );
    },
  );
});

// ── Summary provider ──────────────────────────────────────────────────────────

final summaryProvider =
    FutureProvider.family<SummaryContent, GenerateParams>((ref, params) async {
  if (params.studySetId != null) {
    final setId = params.studySetId!;
    return offlineFallback(
      online: () async {
        final existing = await Supabase.instance.client
            .from('study_sets')
            .select('id, material_id, type, title, items')
            .eq('id', setId)
            .maybeSingle();
        if (existing == null) {
          throw Exception('Shared summary not found.');
        }
        await OfflineStore.putStudySet(Map<String, dynamic>.from(existing));
        return SummaryContent(
          content: _summaryTextFromItems(existing['items']),
          studySetId: existing['id'] as String,
        );
      },
      cached: () {
        final row = OfflineStore.studySet(setId);
        if (row == null) return null;
        return SummaryContent(
          content: _summaryTextFromItems(row['items']),
          studySetId: setId,
        );
      },
    );
  }

  return offlineFallback(
    online: () async {
      final existing =
          await _latestSet(params.materialId, 'summary', columns: _setColumns);

      if (existing != null) {
        await OfflineStore.putStudySet(Map<String, dynamic>.from(existing));
        return SummaryContent(
          content: _summaryTextFromItems(existing['items']),
          studySetId: existing['id'] as String,
        );
      }

      final data = await _post('/generate/summary', {
        'material_id': params.materialId,
      });
      final setId = data['set_id'] as String?;
      final summary = data['summary'] as String;
      if (setId != null) {
        await OfflineStore.putStudySet(_freshSetRow(
            setId, params, 'summary', [
          {'content': summary}
        ]));
      }
      return SummaryContent(content: summary, studySetId: setId);
    },
    cached: () {
      final row = _latestCachedSet(params.materialId, 'summary');
      if (row == null) return null;
      return SummaryContent(
        content: _summaryTextFromItems(row['items']),
        studySetId: row['id'] as String?,
      );
    },
  );
});

/// Parse the `items` column of an mcq study set.
///
/// Shared by the online and cached paths so a quiz opened from the cache is
/// built exactly the way the live one is.
List<McqQuestion> _mcqsFrom(dynamic items) => [
      for (final q in (items as List? ?? const []))
        McqQuestion.fromJson(Map<String, dynamic>.from(q as Map)),
    ];

List<FillBlankItem> _fillBlanksFrom(dynamic items) => [
      for (final q in (items as List? ?? const []))
        FillBlankItem.fromJson(Map<String, dynamic>.from(q as Map)),
    ];

String _summaryTextFromItems(dynamic items) {
  if (items is List && items.isNotEmpty) {
    final first = items.first;
    if (first is Map) {
      final map = Map<String, dynamic>.from(first);
      final content = map['content'] as String?;
      if (content != null && content.trim().isNotEmpty) {
        return content;
      }
    }
  }
  throw Exception('Summary payload is malformed.');
}

// ── Topic quizzes & concept explainer ────────────────────────────────────────
// Study without uploading: the backend generates from a typed topic, grounding
// the questions in the user's own materials whenever their library covers it.
// The result is a real material + study set, so the quiz lands in Saved
// Quizzes and can be redone, reviewed and shared like any other.

/// A material that supplied context for a grounded generation.
class GroundingSource {
  final String materialId;
  final String title;

  const GroundingSource({required this.materialId, required this.title});

  factory GroundingSource.fromJson(Map<String, dynamic> j) => GroundingSource(
        materialId: j['material_id'] as String,
        title: (j['title'] as String?)?.trim().isNotEmpty == true
            ? (j['title'] as String).trim()
            : 'Untitled',
      );
}

List<GroundingSource> _sourcesFrom(dynamic raw) => (raw as List? ?? [])
    .map((s) => GroundingSource.fromJson(Map<String, dynamic>.from(s as Map)))
    .toList();

/// Answers "do my notes cover this?" before a generation is spent.
class TopicPreview {
  final bool grounded;
  final List<GroundingSource> sources;

  /// Topic quizzes left this month. -1 means unlimited.
  final int quotaRemaining;
  final int quotaLimit;

  const TopicPreview({
    required this.grounded,
    required this.sources,
    required this.quotaRemaining,
    required this.quotaLimit,
  });

  bool get isUnlimited => quotaLimit == -1;
  bool get isExhausted => !isUnlimited && quotaRemaining <= 0;

  factory TopicPreview.fromJson(Map<String, dynamic> j) => TopicPreview(
        grounded: j['grounded'] as bool? ?? false,
        sources: _sourcesFrom(j['sources']),
        quotaRemaining: j['quota_remaining'] as int? ?? -1,
        quotaLimit: j['quota_limit'] as int? ?? -1,
      );
}

class TopicQuizResult {
  final String setId;
  final String materialId;
  final int count;
  final bool grounded;
  final List<GroundingSource> sources;

  const TopicQuizResult({
    required this.setId,
    required this.materialId,
    required this.count,
    required this.grounded,
    required this.sources,
  });

  factory TopicQuizResult.fromJson(Map<String, dynamic> j) => TopicQuizResult(
        setId: j['set_id'] as String,
        materialId: j['material_id'] as String,
        count: j['count'] as int? ?? 0,
        grounded: j['grounded'] as bool? ?? false,
        sources: _sourcesFrom(j['sources']),
      );
}

class ConceptExplanation {
  /// Row id in `concept_explanations`. Null only when the cache write failed —
  /// the explanation is still valid, it just can't be saved or re-found.
  final String? id;
  final String concept;
  final String explanation;
  final bool grounded;
  final List<GroundingSource> sources;

  /// Served from storage rather than regenerated: no Gemini call, no quota.
  final bool cached;
  final bool isSaved;
  final DateTime? createdAt;

  const ConceptExplanation({
    this.id,
    required this.concept,
    required this.explanation,
    required this.grounded,
    required this.sources,
    this.cached = false,
    this.isSaved = false,
    this.createdAt,
  });

  ConceptExplanation copyWith({bool? isSaved}) => ConceptExplanation(
        id: id,
        concept: concept,
        explanation: explanation,
        grounded: grounded,
        sources: sources,
        cached: cached,
        isSaved: isSaved ?? this.isSaved,
        createdAt: createdAt,
      );

  factory ConceptExplanation.fromJson(Map<String, dynamic> j) =>
      ConceptExplanation(
        id: j['id'] as String?,
        concept: j['concept'] as String? ?? '',
        explanation: j['explanation'] as String? ?? '',
        grounded: j['grounded'] as bool? ?? false,
        sources: _sourcesFrom(j['sources']),
        cached: j['cached'] as bool? ?? false,
        isSaved: j['is_saved'] as bool? ?? false,
        createdAt: j['created_at'] == null
            ? null
            : DateTime.tryParse(j['created_at'] as String)?.toLocal(),
      );
}

/// Cheap look-ahead — one embedding call, no quota consumed. Safe to call on a
/// debounce as the user types.
Future<TopicPreview> previewTopic(String topic) async {
  final data = await _post('/generate/topic-preview', {'topic': topic});
  return TopicPreview.fromJson(data);
}

Future<TopicQuizResult> generateTopicQuiz({
  required String topic,
  int? count,
  String difficulty = 'basic',
  bool useMyMaterials = true,
}) async {
  final data = await _post('/generate/topic-quiz', {
    'topic': topic,
    'difficulty': difficulty,
    'use_my_materials': useMyMaterials,
    if (count != null) 'count': count,
  });
  return TopicQuizResult.fromJson(data);
}

/// [materialId] scopes the explanation to one document — pass it when the
/// question came from inside a material, leave it null to search everything.
Future<ConceptExplanation> explainConcept({
  required String concept,
  String? materialId,
  bool forceRefresh = false,
}) async {
  final data = await _post('/generate/explain', {
    'concept': concept,
    if (materialId != null) 'material_id': materialId,
    if (forceRefresh) 'force_refresh': true,
  });
  return ConceptExplanation.fromJson(data);
}

/// Pin an explanation to the library, or unpin it.
///
/// Written straight to Supabase rather than through the backend: RLS already
/// scopes the row to its owner, and generation is the only part that needs a
/// server.
Future<void> setExplanationSaved({
  required String explanationId,
  required bool saved,
}) async {
  await Supabase.instance.client
      .from('concept_explanations')
      .update({'is_saved': saved}).eq('id', explanationId);
}

Future<void> deleteExplanation(String explanationId) async {
  await Supabase.instance.client
      .from('concept_explanations')
      .delete()
      .eq('id', explanationId);
}

/// The saved-explanations library, newest activity first.
final savedExplanationsProvider =
    FutureProvider.autoDispose<List<ConceptExplanation>>((ref) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return [];

  final rows = await Supabase.instance.client
      .from('concept_explanations')
      .select(
          'id, concept, explanation, grounded, sources, is_saved, created_at')
      .eq('user_id', userId)
      .eq('is_saved', true)
      .order('updated_at', ascending: false);

  return (rows as List)
      .map((r) =>
          ConceptExplanation.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
});
