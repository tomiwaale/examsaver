import '../../../core/utils/explanation_text.dart';

class ChallengeSession {
  final String id;
  final String challengerId;
  final String opponentId;
  final String? challengerName;
  final String? opponentName;
  final String? topic;
  final String? materialId;
  final String? materialTitle;
  final int questionCount;
  final int timePerQuestion;
  final String status; // pending | active | completed | expired | declined
  final int currentQuestionIndex;
  final DateTime? seenAt;
  final DateTime? startedAt;
  final DateTime? expiresAt;
  final DateTime? completedAt;
  final DateTime createdAt;
  final int notificationAttempts;
  final DateTime? lastNotificationAttemptAt;

  const ChallengeSession({
    required this.id,
    required this.challengerId,
    required this.opponentId,
    this.challengerName,
    this.opponentName,
    this.topic,
    this.materialId,
    this.materialTitle,
    required this.questionCount,
    required this.timePerQuestion,
    required this.status,
    required this.currentQuestionIndex,
    this.seenAt,
    this.startedAt,
    this.expiresAt,
    this.completedAt,
    required this.createdAt,
    this.notificationAttempts = 0,
    this.lastNotificationAttemptAt,
  });

  factory ChallengeSession.fromJson(Map<String, dynamic> j) => ChallengeSession(
        id: j['id'] as String,
        challengerId: j['challenger_id'] as String,
        opponentId: j['opponent_id'] as String,
        challengerName: (j['challenger']
            as Map<String, dynamic>?)?['display_name'] as String?,
        opponentName: (j['opponent'] as Map<String, dynamic>?)?['display_name']
            as String?,
        topic: j['topic'] as String?,
        materialId: j['material_id'] as String?,
        materialTitle: j['material_title'] as String?,
        questionCount: j['question_count'] as int,
        timePerQuestion: j['time_per_question'] as int,
        status: j['status'] as String,
        currentQuestionIndex: (j['current_question_index'] as int?) ?? 0,
        seenAt: j['seen_at'] != null
            ? DateTime.parse(j['seen_at'] as String)
            : null,
        startedAt: j['started_at'] != null
            ? DateTime.parse(j['started_at'] as String)
            : null,
        expiresAt: j['expires_at'] != null
            ? DateTime.parse(j['expires_at'] as String)
            : null,
        completedAt: j['completed_at'] != null
            ? DateTime.parse(j['completed_at'] as String)
            : null,
        createdAt: DateTime.parse(j['created_at'] as String),
        notificationAttempts: (j['notification_attempts'] as int?) ?? 0,
        lastNotificationAttemptAt: j['last_notification_attempt_at'] != null
            ? DateTime.parse(j['last_notification_attempt_at'] as String)
            : null,
      );

  String get displayTopic => topic ?? materialTitle ?? 'Quiz Challenge';
  bool get hasBeenSeen => seenAt != null;
  bool get acceptWindowStarted => expiresAt != null;
  bool get isExpired =>
      status == 'expired' ||
      (status == 'pending' &&
          expiresAt != null &&
          DateTime.now().toUtc().isAfter(expiresAt!));
  int? get secondsUntilExpiry {
    final deadline = expiresAt;
    if (deadline == null) return null;
    return deadline.difference(DateTime.now().toUtc()).inSeconds.clamp(0, 240);
  }

  DateTime? get endAt =>
      startedAt?.add(Duration(seconds: questionCount * timePerQuestion));
  String? displayNameFor(String userId) {
    if (userId == challengerId) return challengerName;
    if (userId == opponentId) return opponentName;
    return null;
  }
}

class ChallengeQuestion {
  final String id;
  final String sessionId;
  final int index;
  final String question;
  final List<String> options;
  final int correctIndex;
  final String? explanation;
  final String? reference;

  const ChallengeQuestion({
    required this.id,
    required this.sessionId,
    required this.index,
    required this.question,
    required this.options,
    required this.correctIndex,
    this.explanation,
    this.reference,
  });

  factory ChallengeQuestion.fromJson(Map<String, dynamic> j) =>
      ChallengeQuestion(
        id: j['id'] as String,
        sessionId: j['session_id'] as String,
        index: j['index'] as int,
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

class ChallengeAnswer {
  final String sessionId;
  final String questionId;
  final String userId;
  final int selectedIndex;
  final bool isCorrect;
  final int timeTakenMs;
  final int points;

  const ChallengeAnswer({
    required this.sessionId,
    required this.questionId,
    required this.userId,
    required this.selectedIndex,
    required this.isCorrect,
    required this.timeTakenMs,
    required this.points,
  });

  factory ChallengeAnswer.fromJson(Map<String, dynamic> j) => ChallengeAnswer(
        sessionId: j['session_id'] as String,
        questionId: j['question_id'] as String,
        userId: j['user_id'] as String,
        selectedIndex: j['selected_index'] as int,
        isCorrect: j['is_correct'] as bool,
        timeTakenMs: j['time_taken_ms'] as int,
        points: j['points'] as int,
      );

  static int calcPoints(bool isCorrect, int timeTakenMs, int timeLimitSeconds) {
    if (!isCorrect) return 0;
    const base = 100;
    final penalty = ((timeTakenMs / 1000) / timeLimitSeconds * 50).round();
    return (base - penalty).clamp(10, 100);
  }
}
