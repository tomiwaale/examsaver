import 'dart:math' as math;

/// How ready the user is judged to be, from the composite readiness score.
/// Bands exist so copy and colour are decided in one place rather than by
/// scattered `pct >= 80` checks.
enum ReadinessBand { notStarted, atRisk, gettingThere, almostReady, examReady }

/// One material's preparedness snapshot, as computed by the `get_exam_readiness`
/// RPC (migration 085). Every percentage is 0–100.
class ExamReadiness {
  final String materialId;

  /// Every question and flashcard generated from the material (archived study
  /// sets excluded) — the denominator for [coveragePct] and [masteryPct].
  final int totalItems;
  final int attemptedItems;
  final int masteredItems;

  /// Mastered items that SM-2 says have decayed and need re-review.
  final int dueItems;

  final int coveragePct;
  final int masteryPct;
  final int retentionPct;

  /// Mean of the last five recorded quiz attempts, or null when the user has
  /// only ever used flashcards. Null means "not measured", never "scored 0" —
  /// the RPC drops its weight rather than counting it against them.
  final int? accuracyPct;

  final int readinessPct;

  /// Items touched in the last 7 days — the basis for the pace check.
  final int practiced7d;
  final DateTime? lastStudiedAt;

  const ExamReadiness({
    required this.materialId,
    required this.totalItems,
    required this.attemptedItems,
    required this.masteredItems,
    required this.dueItems,
    required this.coveragePct,
    required this.masteryPct,
    required this.retentionPct,
    required this.accuracyPct,
    required this.readinessPct,
    required this.practiced7d,
    required this.lastStudiedAt,
  });

  /// Stand-in for a material the RPC returned no row for — a material whose
  /// questions haven't been generated yet reads as "nothing to measure",
  /// which is a real state, not an error.
  factory ExamReadiness.empty(String materialId) => ExamReadiness(
        materialId: materialId,
        totalItems: 0,
        attemptedItems: 0,
        masteredItems: 0,
        dueItems: 0,
        coveragePct: 0,
        masteryPct: 0,
        retentionPct: 0,
        accuracyPct: null,
        readinessPct: 0,
        practiced7d: 0,
        lastStudiedAt: null,
      );

  factory ExamReadiness.fromJson(Map<String, dynamic> j) => ExamReadiness(
        materialId: j['material_id'] as String,
        totalItems: _int(j['total_items']),
        attemptedItems: _int(j['attempted_items']),
        masteredItems: _int(j['mastered_items']),
        dueItems: _int(j['due_items']),
        coveragePct: _int(j['coverage_pct']),
        masteryPct: _int(j['mastery_pct']),
        retentionPct: _int(j['retention_pct']),
        accuracyPct:
            j['accuracy_pct'] == null ? null : _int(j['accuracy_pct']),
        readinessPct: _int(j['readiness_pct']),
        practiced7d: _int(j['practiced_7d']),
        lastStudiedAt: j['last_studied_at'] == null
            ? null
            : DateTime.parse(j['last_studied_at'] as String).toLocal(),
      );

  /// True once there is anything at all to measure against.
  bool get hasQuestions => totalItems > 0;

  bool get hasStarted => attemptedItems > 0;

  /// Items still to master before the whole pool is covered.
  int get remainingItems => math.max(0, totalItems - masteredItems);

  ReadinessBand get band {
    if (!hasQuestions || !hasStarted) return ReadinessBand.notStarted;
    if (readinessPct >= 85) return ReadinessBand.examReady;
    if (readinessPct >= 65) return ReadinessBand.almostReady;
    if (readinessPct >= 40) return ReadinessBand.gettingThere;
    return ReadinessBand.atRisk;
  }

  String get bandLabel => switch (band) {
        ReadinessBand.notStarted => 'Not started',
        ReadinessBand.atRisk => 'At risk',
        ReadinessBand.gettingThere => 'Getting there',
        ReadinessBand.almostReady => 'Almost ready',
        ReadinessBand.examReady => 'Exam ready',
      };

  /// Items to master per day to cover the pool by exam day. [daysLeft] of 0
  /// (exam today) collapses to "everything that's left".
  int itemsPerDay(int daysLeft) {
    if (remainingItems == 0) return 0;
    if (daysLeft <= 0) return remainingItems;
    return (remainingItems / daysLeft).ceil();
  }

  /// Whether the last week's pace would finish the remaining items in time.
  /// Unknowable before any practice, so a fresh material is not called behind.
  bool isOnTrack(int daysLeft) {
    if (remainingItems == 0) return true;
    if (!hasStarted) return false;
    return practiced7d / 7 >= itemsPerDay(daysLeft);
  }

  /// The single most useful next step, picked in priority order: generate,
  /// then start, then repair decay, then close the gap.
  String nextAction(int daysLeft) {
    if (!hasQuestions) {
      return 'Generate questions from this material to start tracking readiness';
    }
    if (!hasStarted) {
      return 'Take your first quiz to see where you stand';
    }
    if (remainingItems == 0) {
      return dueItems > 0
          ? 'Everything is mastered — refresh $dueItems ${_items(dueItems)} to hold it'
          : 'Fully mastered and fresh. Light reviews from here.';
    }
    // Decay outranks new ground once most of the pool is already covered:
    // re-earning what you had is cheaper than mastering what you haven't.
    if (dueItems > 0 && masteryPct >= 60) {
      return '$dueItems mastered ${_items(dueItems)} ${dueItems == 1 ? 'has' : 'have'} gone stale — review ${dueItems == 1 ? 'it' : 'them'} first';
    }
    final perDay = itemsPerDay(daysLeft);
    if (daysLeft <= 0) {
      return '$remainingItems ${_items(remainingItems)} left — focus on your weakest topics';
    }
    return 'Master $perDay ${_items(perDay)} a day to be ready in time';
  }

  static String _items(int n) => n == 1 ? 'item' : 'items';

  static int _int(Object? v) => switch (v) {
        int i => i,
        num n => n.round(),
        String s => int.tryParse(s) ?? 0,
        _ => 0,
      };
}
