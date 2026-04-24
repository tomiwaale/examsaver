import 'dart:math' as math;

// ─── Competition ──────────────────────────────────────────────────────────────
class CompetitionModel {
  final String id;
  final String orgId;
  final String? orgName;
  final String? orgLogoUrl;
  final String title;
  final String? description;
  final String? bannerUrl;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final int durationSeconds;
  final String visibility;   // 'public' | 'invite_only'
  final String? inviteCode;
  final String? eligibilityEmailDomain;
  final int? maxParticipants;
  final bool randomizeQuestions;
  final bool randomizeOptions;
  final bool showExplanations;
  final String status;       // 'draft' | 'published' | 'live' | 'ended' | 'cancelled'
  final int questionCount;
  final int participantCount;

  const CompetitionModel({
    required this.id,
    required this.orgId,
    this.orgName,
    this.orgLogoUrl,
    required this.title,
    this.description,
    this.bannerUrl,
    this.startsAt,
    this.endsAt,
    required this.durationSeconds,
    required this.visibility,
    this.inviteCode,
    this.eligibilityEmailDomain,
    this.maxParticipants,
    required this.randomizeQuestions,
    required this.randomizeOptions,
    required this.showExplanations,
    required this.status,
    required this.questionCount,
    required this.participantCount,
  });

  factory CompetitionModel.fromJson(Map<String, dynamic> j) {
    final org = j['organizations'] as Map<String, dynamic>?;
    return CompetitionModel(
      id: j['id'] as String,
      orgId: j['org_id'] as String,
      orgName: org?['name'] as String?,
      orgLogoUrl: org?['logo_url'] as String?,
      title: j['title'] as String,
      description: j['description'] as String?,
      bannerUrl: j['banner_url'] as String?,
      startsAt: j['starts_at'] != null ? DateTime.parse(j['starts_at'] as String) : null,
      endsAt: j['ends_at'] != null ? DateTime.parse(j['ends_at'] as String) : null,
      durationSeconds: (j['duration_seconds'] as num).toInt(),
      visibility: j['visibility'] as String,
      inviteCode: j['invite_code'] as String?,
      eligibilityEmailDomain: j['eligibility_email_domain'] as String?,
      maxParticipants: (j['max_participants'] as num?)?.toInt(),
      randomizeQuestions: (j['randomize_questions'] as bool?) ?? true,
      randomizeOptions: (j['randomize_options'] as bool?) ?? true,
      showExplanations: (j['show_explanations'] as bool?) ?? true,
      status: j['status'] as String,
      questionCount: (j['question_count'] as num?)?.toInt() ?? 0,
      participantCount: (j['participant_count'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isLive => status == 'live';
  bool get isPublished => status == 'published';
  bool get isEnded => status == 'ended';
  bool get isActive => status == 'published' || status == 'live';

  /// Whether the quiz-taking window is currently open
  bool get isWithinWindow {
    final now = DateTime.now().toUtc();
    final start = startsAt?.toUtc();
    final end = endsAt?.toUtc();
    if (start != null && now.isBefore(start)) return false;
    if (end != null && now.isAfter(end)) return false;
    return isActive;
  }

  Duration? get timeUntilStart {
    final start = startsAt;
    if (start == null) return null;
    final diff = start.difference(DateTime.now().toUtc());
    return diff.isNegative ? null : diff;
  }

  String get durationLabel {
    final m = durationSeconds ~/ 60;
    if (m < 60) return '$m min';
    final h = m ~/ 60;
    final rem = m % 60;
    return rem > 0 ? '${h}h ${rem}m' : '${h}h';
  }
}

// ─── CompetitionQuestion ──────────────────────────────────────────────────────
class CompetitionQuestion {
  final String id;
  final String competitionId;
  final String questionText;
  final List<String> options;         // always 4
  final int correctOption;            // 0-indexed into `options`
  final String? explanation;
  final String? topic;
  final String difficulty;
  final int displayOrder;

  const CompetitionQuestion({
    required this.id,
    required this.competitionId,
    required this.questionText,
    required this.options,
    required this.correctOption,
    this.explanation,
    this.topic,
    required this.difficulty,
    required this.displayOrder,
  });

  factory CompetitionQuestion.fromJson(Map<String, dynamic> j) =>
      CompetitionQuestion(
        id: j['id'] as String,
        competitionId: j['competition_id'] as String,
        questionText: j['question_text'] as String,
        options: List<String>.from(j['options'] as List),
        correctOption: (j['correct_option'] as num).toInt(),
        explanation: j['explanation'] as String?,
        topic: j['topic'] as String?,
        difficulty: (j['difficulty'] as String?) ?? 'medium',
        displayOrder: (j['display_order'] as num?)?.toInt() ?? 0,
      );

  CompetitionQuestion copyWith({List<String>? options, int? correctOption}) =>
      CompetitionQuestion(
        id: id,
        competitionId: competitionId,
        questionText: questionText,
        options: options ?? this.options,
        correctOption: correctOption ?? this.correctOption,
        explanation: explanation,
        topic: topic,
        difficulty: difficulty,
        displayOrder: displayOrder,
      );
}

// ─── CompetitionAttempt ───────────────────────────────────────────────────────
class CompetitionAttempt {
  final String id;
  final String competitionId;
  final String userId;
  final List<String> questionOrder;   // question IDs in presented order
  final List<AttemptAnswer> answers;
  final DateTime startedAt;
  final DateTime? submittedAt;
  final int score;
  final bool isComplete;

  CompetitionAttempt({
    required this.id,
    required this.competitionId,
    required this.userId,
    required this.questionOrder,
    required this.answers,
    required this.startedAt,
    this.submittedAt,
    required this.score,
    required this.isComplete,
  });

  factory CompetitionAttempt.fromJson(Map<String, dynamic> j) =>
      CompetitionAttempt(
        id: j['id'] as String,
        competitionId: j['competition_id'] as String,
        userId: j['user_id'] as String,
        questionOrder: List<String>.from(j['question_order'] as List? ?? []),
        answers: ((j['answers'] as List?) ?? [])
            .map((a) => AttemptAnswer.fromJson(a as Map<String, dynamic>))
            .toList(),
        startedAt: DateTime.parse(j['started_at'] as String),
        submittedAt: j['submitted_at'] != null
            ? DateTime.parse(j['submitted_at'] as String)
            : null,
        score: (j['score'] as num?)?.toInt() ?? 0,
        isComplete: (j['is_complete'] as bool?) ?? false,
      );

  /// Deadline this student must submit by
  DateTime get deadline =>
      startedAt.add(Duration(seconds: _durationFromParent ?? 1800));

  // Injected after fetch
  int? _durationFromParent;
  CompetitionAttempt withDuration(int seconds) {
    final copy = CompetitionAttempt(
      id: id, competitionId: competitionId, userId: userId,
      questionOrder: questionOrder, answers: answers,
      startedAt: startedAt, submittedAt: submittedAt,
      score: score, isComplete: isComplete,
    ).._durationFromParent = seconds;
    return copy;
  }

  int get secondsRemaining {
    final d = _durationFromParent ?? 1800;
    final elapsed = DateTime.now().toUtc().difference(startedAt.toUtc()).inSeconds;
    return (d - elapsed).clamp(0, d);
  }
}

class AttemptAnswer {
  final String questionId;
  final int selectedOption;
  final bool isCorrect;
  final int timeTakenMs;

  const AttemptAnswer({
    required this.questionId,
    required this.selectedOption,
    required this.isCorrect,
    required this.timeTakenMs,
  });

  factory AttemptAnswer.fromJson(Map<String, dynamic> j) => AttemptAnswer(
        questionId: j['question_id'] as String,
        selectedOption: (j['selected_option'] as num).toInt(),
        isCorrect: (j['is_correct'] as bool?) ?? false,
        timeTakenMs: (j['time_taken_ms'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'question_id': questionId,
        'selected_option': selectedOption,
        'is_correct': isCorrect,
        'time_taken_ms': timeTakenMs,
      };
}

// ─── LeaderboardEntry ─────────────────────────────────────────────────────────
class LeaderboardEntry {
  final String userId;
  final String? displayName;
  final String? avatarUrl;
  final int score;
  final int rank;

  const LeaderboardEntry({
    required this.userId,
    this.displayName,
    this.avatarUrl,
    required this.score,
    required this.rank,
  });

  factory LeaderboardEntry.fromJson(Map<String, dynamic> j) => LeaderboardEntry(
        userId: j['user_id'] as String,
        displayName: j['display_name'] as String?,
        avatarUrl: j['avatar_url'] as String?,
        score: (j['score'] as num?)?.toInt() ?? 0,
        rank: (j['rank'] as num?)?.toInt() ?? 0,
      );
}

// ─── Randomization helper ─────────────────────────────────────────────────────
List<CompetitionQuestion> applyRandomization({
  required List<CompetitionQuestion> questions,
  required String userId,
  required String competitionId,
  required bool randomizeQuestions,
  required bool randomizeOptions,
}) {
  // Deterministic seed so the same user always sees the same order
  final seedStr = userId + competitionId;
  final seed = seedStr.codeUnits.fold(0, (a, b) => a ^ (b * 2654435761));
  final rng = math.Random(seed.abs());

  var result = List<CompetitionQuestion>.from(questions);

  if (randomizeQuestions) {
    // Fisher-Yates with deterministic RNG
    for (var i = result.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final tmp = result[i];
      result[i] = result[j];
      result[j] = tmp;
    }
  }

  if (randomizeOptions) {
    result = result.map((q) {
      final indexed = q.options.asMap().entries.toList();
      for (var i = indexed.length - 1; i > 0; i--) {
        final j = rng.nextInt(i + 1);
        final tmp = indexed[i];
        indexed[i] = indexed[j];
        indexed[j] = tmp;
      }
      final newOptions = indexed.map((e) => e.value).toList();
      final newCorrect = indexed.indexWhere((e) => e.key == q.correctOption);
      return q.copyWith(options: newOptions, correctOption: newCorrect);
    }).toList();
  }

  return result;
}
