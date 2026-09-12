import '../../../core/utils/explanation_text.dart';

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

  /// Whether the quiz-taking window is currently open.
  ///
  /// Mirrors the gate in `start_competition_attempt`: a live competition is
  /// open, a published one opens at its start time, and a published one with no
  /// start time waits for an organiser to take it live. Keeping the two in step
  /// is what stops the app offering an "Enter Quiz" button the server refuses.
  bool get isWithinWindow {
    final now = DateTime.now().toUtc();
    final end = endsAt?.toUtc();
    if (end != null && now.isAfter(end)) return false;
    if (isLive) return true;
    final start = startsAt?.toUtc();
    return isPublished && start != null && !now.isBefore(start);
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
/// A question as the server hands it to a student.
///
/// [correctOption] and [explanation] are null until the student has answered:
/// the answer key stays in the database and comes back one question at a time
/// from `submit_competition_answer`. Options arrive already shuffled by the
/// server, so the indices here are the ones to send back.
class CompetitionQuestion {
  final String id;
  final String competitionId;
  final String questionText;
  final List<String> options;         // always 4
  final int? correctOption;           // 0-indexed into `options`; null until answered
  final String? explanation;          // null until answered
  final String? topic;
  final String difficulty;
  final int displayOrder;

  const CompetitionQuestion({
    required this.id,
    required this.competitionId,
    required this.questionText,
    required this.options,
    this.correctOption,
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
        correctOption: (j['correct_option'] as num?)?.toInt(),
        explanation: reconcileExplanation(
          j['explanation'] as String?,
          (j['correct_option'] as num?)?.toInt() ?? -1,
        ),
        topic: j['topic'] as String?,
        difficulty: (j['difficulty'] as String?) ?? 'medium',
        displayOrder: (j['display_order'] as num?)?.toInt() ?? 0,
      );
}

/// What the server sends back after grading a single answer.
class AnswerReveal {
  final bool isCorrect;
  final int selectedOption;
  final int? correctOption;
  final String? explanation;
  /// The question's own timer ran out before an answer was chosen. No credit,
  /// and nothing was selected — [selectedOption] is -1.
  final bool timedOut;

  const AnswerReveal({
    required this.isCorrect,
    required this.selectedOption,
    this.correctOption,
    this.explanation,
    this.timedOut = false,
  });

  factory AnswerReveal.fromJson(Map<String, dynamic> j) => AnswerReveal(
        isCorrect: (j['is_correct'] as bool?) ?? false,
        selectedOption: (j['selected_option'] as num?)?.toInt() ?? -1,
        correctOption: (j['correct_option'] as num?)?.toInt(),
        explanation: reconcileExplanation(
          j['explanation'] as String?,
          (j['correct_option'] as num?)?.toInt() ?? -1,
        ),
        timedOut: (j['timed_out'] as bool?) ?? false,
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
  /// When this attempt stops accepting answers, per the server: the student's
  /// own timer capped by the competition window. Only present on payloads that
  /// come from the attempt RPCs.
  final DateTime? deadlineAt;
  /// The server's clock at the moment this payload was built, so the countdown
  /// can be run against it rather than a device clock that may be wrong.
  final DateTime? serverNow;
  /// Set only when the organisation put a timer on each question. The whole
  /// per-question countdown is server-enforced; this is here to label it.
  final int? secondsPerQuestion;
  /// When the question the student is currently on stops accepting an answer.
  /// Null when the competition uses a single whole-quiz budget.
  final DateTime? questionDeadlineAt;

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
    this.deadlineAt,
    this.serverNow,
    this.secondsPerQuestion,
    this.questionDeadlineAt,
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
        deadlineAt: j['deadline_at'] != null
            ? DateTime.parse(j['deadline_at'] as String)
            : null,
        serverNow: j['server_now'] != null
            ? DateTime.parse(j['server_now'] as String)
            : null,
        secondsPerQuestion: (j['seconds_per_question'] as num?)?.toInt(),
        questionDeadlineAt: j['question_deadline_at'] != null
            ? DateTime.parse(j['question_deadline_at'] as String)
            : null,
      );
}

class AttemptAnswer {
  final String questionId;
  /// Null when the question's timer ran out before anything was chosen — the
  /// server records the forfeit with no selection.
  final int? selectedOption;
  final bool isCorrect;
  final int timeTakenMs;
  final bool timedOut;

  const AttemptAnswer({
    required this.questionId,
    required this.selectedOption,
    required this.isCorrect,
    required this.timeTakenMs,
    this.timedOut = false,
  });

  factory AttemptAnswer.fromJson(Map<String, dynamic> j) => AttemptAnswer(
        questionId: j['question_id'] as String,
        selectedOption: (j['selected_option'] as num?)?.toInt(),
        isCorrect: (j['is_correct'] as bool?) ?? false,
        timeTakenMs: (j['time_taken_ms'] as num?)?.toInt() ?? 0,
        timedOut: (j['timed_out'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        'question_id': questionId,
        'selected_option': selectedOption,
        'is_correct': isCorrect,
        'time_taken_ms': timeTakenMs,
        'timed_out': timedOut,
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
