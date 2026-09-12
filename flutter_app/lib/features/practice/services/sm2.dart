/// Client-side SM-2 — a port of `backend/app/services/spaced_repetition.py`.
///
/// The server stays the authority on scheduling. Every review taken offline is
/// replayed through `POST /flashcards/review` on reconnect, and the schedule
/// the server computes there is what finally lands in `card_reviews`. This port
/// exists so that a card rated with no network can immediately show the right
/// "next review" and take the right place in the due queue — not so the client
/// can own the forgetting curve.
///
/// Because both sides compute the same review, they have to agree digit for
/// digit, or a deck studied on a plane would re-sort itself the moment it
/// synced. Two details carry that agreement and are easy to lose:
///
///  * **Rounding.** Python's `round()` is half-to-even; Dart's `.round()` is
///    half-away-from-zero. They diverge on exact .5 products (`5 * 2.5` →
///    12 there, 13 here), which is reachable from any prior state the database
///    happens to hold. [_roundHalfToEven] matches Python deliberately.
///  * **The 365-day clamp** applies only on the third and later repetition,
///    mirroring where the Python puts it — not to every interval.
library;

/// SM-2 quality scores for the four buttons the user actually sees.
const _ratingQuality = <String, int>{
  'again': 0,
  'hard': 2,
  'good': 4,
  'easy': 5,
};

/// The four ratings, in the order the session screen shows them.
const kFlashcardRatings = ['again', 'hard', 'good', 'easy'];

bool isValidRating(String rating) => _ratingQuality.containsKey(rating);

/// The scheduling state a review produces — the same fields `card_reviews`
/// stores, and the same ones the backend returns.
class Sm2State {
  final int intervalDays;
  final double easeFactor;
  final int repetitions;
  final DateTime reviewedAt;
  final DateTime nextReviewAt;

  const Sm2State({
    required this.intervalDays,
    required this.easeFactor,
    required this.repetitions,
    required this.reviewedAt,
    required this.nextReviewAt,
  });
}

/// Schedule the next sighting of a card just rated [rating].
///
/// [now] defaults to the current instant; pass it explicitly when replaying a
/// review that was taken earlier offline, so the interval counts from when the
/// user actually answered rather than from when the queue happened to drain.
Sm2State computeSm2({
  required String rating,
  required int prevRepetitions,
  required double prevEaseFactor,
  required int prevIntervalDays,
  DateTime? now,
}) {
  final q = _ratingQuality[rating];
  if (q == null) {
    throw ArgumentError.value(rating, 'rating', 'Unsupported rating');
  }

  final reviewedAt = (now ?? DateTime.now()).toUtc();

  final int repetitions;
  final int intervalDays;
  if (q < 3) {
    // A miss (or a struggle) puts the card back at the start of the ladder.
    repetitions = 0;
    intervalDays = 1;
  } else {
    if (prevRepetitions == 0) {
      intervalDays = 1;
    } else if (prevRepetitions == 1) {
      intervalDays = 6;
    } else {
      final grown = _roundHalfToEven(prevIntervalDays * prevEaseFactor);
      intervalDays = grown.clamp(1, 365);
    }
    repetitions = prevRepetitions + 1;
  }

  final rawEase = prevEaseFactor + 0.1 - (5 - q) * (0.08 + (5 - q) * 0.02);
  final easeFactor = rawEase.clamp(1.3, 4.0);

  // "Again" means the user drew a blank: bring the card back inside the same
  // session rather than tomorrow.
  final nextReviewAt = rating == 'again'
      ? reviewedAt.add(const Duration(minutes: 1))
      : reviewedAt.add(Duration(days: intervalDays));

  return Sm2State(
    intervalDays: intervalDays,
    easeFactor: easeFactor,
    repetitions: repetitions,
    reviewedAt: reviewedAt,
    nextReviewAt: nextReviewAt,
  );
}

/// Python's `round()` — half rounds toward the even neighbour.
///
/// See the library comment: this is what keeps an offline schedule identical to
/// the one the server recomputes on replay.
int _roundHalfToEven(double value) {
  final floor = value.floorToDouble();
  final diff = value - floor;
  if (diff > 0.5) return floor.toInt() + 1;
  if (diff < 0.5) return floor.toInt();
  final lower = floor.toInt();
  return lower.isEven ? lower : lower + 1;
}
