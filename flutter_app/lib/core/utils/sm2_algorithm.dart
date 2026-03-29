/// SM-2 Spaced Repetition Algorithm (SuperMemo 2)
///
/// Returns the next review date and updated card state based on
/// the user's self-assessment rating.
///
/// Ratings:  again=0  hard=1  good=2  easy=3

class Sm2Result {
  final int intervalDays;
  final double easeFactor;
  final int repetitions;
  final DateTime nextReviewAt;

  const Sm2Result({
    required this.intervalDays,
    required this.easeFactor,
    required this.repetitions,
    required this.nextReviewAt,
  });
}

class Sm2Algorithm {
  static const double _minEaseFactor = 1.3;

  /// [rating]       : 0=again, 1=hard, 2=good, 3=easy
  /// [repetitions]  : number of successful reviews so far
  /// [intervalDays] : current interval in days
  /// [easeFactor]   : current ease factor (default 2.5)
  static Sm2Result calculate({
    required int rating,
    required int repetitions,
    required int intervalDays,
    required double easeFactor,
  }) {
    assert(rating >= 0 && rating <= 3);

    int newInterval;
    int newRepetitions = repetitions;
    double newEase = easeFactor;

    if (rating < 2) {
      // Failed — restart
      newRepetitions = 0;
      newInterval = rating == 0 ? 0 : 1; // again=0 min, hard=1 day
    } else {
      // Passed
      newRepetitions = repetitions + 1;
      if (repetitions == 0) {
        newInterval = 1;
      } else if (repetitions == 1) {
        newInterval = 3;
      } else {
        newInterval = (intervalDays * newEase).round();
      }

      // Ease factor adjustment
      // rating 2 (good) = 0 change, rating 3 (easy) = +0.15, hard = -0.15
      newEase = easeFactor + (0.1 - (3 - rating) * (0.08 + (3 - rating) * 0.02));
      newEase = newEase.clamp(_minEaseFactor, 4.0);

      // Easy bonus
      if (rating == 3) newInterval = (newInterval * 1.3).round();
    }

    final now = DateTime.now();
    final nextReview = newInterval == 0
        ? now.add(const Duration(minutes: 1))
        : now.add(Duration(days: newInterval));

    return Sm2Result(
      intervalDays: newInterval,
      easeFactor: newEase,
      repetitions: newRepetitions,
      nextReviewAt: nextReview,
    );
  }
}
