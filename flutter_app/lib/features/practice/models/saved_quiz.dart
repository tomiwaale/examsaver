/// A quiz the user generated and can come back to and redo.
///
/// Backed by a `study_sets` row of type `mcq` or `fill_blank`. Every
/// generation creates a new row, so a material can hold many saved quizzes.
/// Shaped by the `get_saved_quizzes` RPC, which joins in the material title
/// and the user's attempt aggregates.
class SavedQuiz {
  final String id;
  final String materialId;
  final String materialTitle;

  /// 'mcq' | 'fill_blank'
  final String type;

  /// User-facing name. Defaults to material + settings, and is renameable.
  final String title;

  /// 'basic' | 'easy' | 'medium' | 'hard'
  final String difficulty;
  final bool usmleMode;
  final int questionCount;
  final DateTime createdAt;

  final int attemptCount;
  final double? bestScorePct;
  final double? lastScorePct;
  final DateTime? lastAttemptedAt;

  /// 0-based question a paused attempt resumes at, or null when there's no
  /// in-progress draft.
  final int? draftQuestionIndex;

  const SavedQuiz({
    required this.id,
    required this.materialId,
    required this.materialTitle,
    required this.type,
    required this.title,
    required this.difficulty,
    required this.usmleMode,
    required this.questionCount,
    required this.createdAt,
    required this.attemptCount,
    this.bestScorePct,
    this.lastScorePct,
    this.lastAttemptedAt,
    this.draftQuestionIndex,
  });

  factory SavedQuiz.fromJson(Map<String, dynamic> json) {
    return SavedQuiz(
      id: json['id'] as String,
      materialId: json['material_id'] as String,
      materialTitle: (json['material_title'] as String?) ?? '',
      type: (json['type'] as String?) ?? 'mcq',
      title: (json['title'] as String?)?.trim().isNotEmpty == true
          ? (json['title'] as String).trim()
          : ((json['material_title'] as String?) ?? 'Untitled quiz'),
      difficulty: (json['difficulty'] as String?) ?? 'basic',
      usmleMode: (json['usmle_mode'] as bool?) ?? false,
      questionCount: (json['question_count'] as num?)?.toInt() ?? 0,
      createdAt:
          DateTime.tryParse(json['created_at'] as String? ?? '')?.toLocal() ??
              DateTime.now(),
      attemptCount: (json['attempt_count'] as num?)?.toInt() ?? 0,
      bestScorePct: (json['best_score_pct'] as num?)?.toDouble(),
      lastScorePct: (json['last_score_pct'] as num?)?.toDouble(),
      lastAttemptedAt:
          DateTime.tryParse(json['last_attempted_at'] as String? ?? '')
              ?.toLocal(),
      draftQuestionIndex: (json['draft_question_index'] as num?)?.toInt(),
    );
  }

  bool get isMcq => type == 'mcq';
  bool get hasBeenAttempted => attemptCount > 0;

  /// True when a paused attempt is waiting to be resumed.
  bool get hasDraft => draftQuestionIndex != null;

  String get typeLabel => isMcq ? 'Multiple choice' : 'Fill in the blank';

  /// True once a later attempt beat the first one — drives the "improving" cue.
  bool get isImproving =>
      attemptCount > 1 &&
      bestScorePct != null &&
      lastScorePct != null &&
      lastScorePct! >= bestScorePct!;
}

/// One completed run of a saved quiz.
class QuizAttempt {
  final String id;
  final String studySetId;
  final int attemptNumber;
  final int totalQuestions;
  final int correctCount;
  final double scorePct;
  final int? durationSeconds;
  final DateTime completedAt;

  const QuizAttempt({
    required this.id,
    required this.studySetId,
    required this.attemptNumber,
    required this.totalQuestions,
    required this.correctCount,
    required this.scorePct,
    required this.completedAt,
    this.durationSeconds,
  });

  factory QuizAttempt.fromJson(Map<String, dynamic> json) {
    return QuizAttempt(
      id: json['id'] as String,
      studySetId: json['study_set_id'] as String,
      attemptNumber: (json['attempt_number'] as num?)?.toInt() ?? 1,
      totalQuestions: (json['total_questions'] as num?)?.toInt() ?? 0,
      correctCount: (json['correct_count'] as num?)?.toInt() ?? 0,
      scorePct: (json['score_pct'] as num?)?.toDouble() ?? 0,
      durationSeconds: (json['duration_seconds'] as num?)?.toInt(),
      completedAt:
          DateTime.tryParse(json['completed_at'] as String? ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}
