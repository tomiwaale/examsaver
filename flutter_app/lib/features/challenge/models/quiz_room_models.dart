import '../../../core/utils/explanation_text.dart';

class QuizRoom {
  final String id;
  final String hostId;
  final String code;
  final String shareToken;
  final String? topic;
  final String? materialId;
  final String? materialTitle;
  final int questionCount;
  final int timePerQuestion;
  final String status; // lobby | active | completed | expired
  final int maxPlayers;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final DateTime? expiresAt;
  final DateTime createdAt;

  const QuizRoom({
    required this.id,
    required this.hostId,
    required this.code,
    required this.shareToken,
    this.topic,
    this.materialId,
    this.materialTitle,
    required this.questionCount,
    required this.timePerQuestion,
    required this.status,
    required this.maxPlayers,
    this.startedAt,
    this.completedAt,
    this.expiresAt,
    required this.createdAt,
  });

  factory QuizRoom.fromJson(Map<String, dynamic> j) => QuizRoom(
        id: j['id'] as String,
        hostId: j['host_id'] as String,
        code: j['code'] as String,
        shareToken: j['share_token'] as String,
        topic: j['topic'] as String?,
        materialId: j['material_id'] as String?,
        materialTitle: j['material_title'] as String?,
        questionCount: j['question_count'] as int,
        timePerQuestion: j['time_per_question'] as int,
        status: j['status'] as String,
        maxPlayers: j['max_players'] as int,
        startedAt: j['started_at'] != null
            ? DateTime.parse(j['started_at'] as String).toLocal()
            : null,
        completedAt: j['completed_at'] != null
            ? DateTime.parse(j['completed_at'] as String).toLocal()
            : null,
        expiresAt: j['expires_at'] != null
            ? DateTime.parse(j['expires_at'] as String).toLocal()
            : null,
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
      );

  String get displayTopic => topic ?? materialTitle ?? 'Quiz Room';

  DateTime? get endAt => startedAt?.add(
        Duration(seconds: questionCount * timePerQuestion),
      );

  int get currentQuestionIndex {
    if (startedAt == null) return 0;
    final elapsed = DateTime.now().difference(startedAt!).inSeconds;
    return (elapsed ~/ timePerQuestion).clamp(0, questionCount - 1);
  }

  bool get isOver =>
      status == 'completed' ||
      status == 'expired' ||
      (endAt != null && DateTime.now().isAfter(endAt!));
}

class QuizRoomPlayer {
  final String id;
  final String roomId;
  final String? userId;
  final String? guestName;
  final String? guestToken;
  final String displayName;
  final String? avatarUrl;
  final int score;
  final int? rank;
  final bool finished;
  final DateTime joinedAt;

  const QuizRoomPlayer({
    required this.id,
    required this.roomId,
    this.userId,
    this.guestName,
    this.guestToken,
    required this.displayName,
    this.avatarUrl,
    required this.score,
    this.rank,
    required this.finished,
    required this.joinedAt,
  });

  bool get isGuest => userId == null;

  factory QuizRoomPlayer.fromJson(Map<String, dynamic> j) => QuizRoomPlayer(
        id: j['id'] as String,
        roomId: j['room_id'] as String,
        userId: j['user_id'] as String?,
        guestName: j['guest_name'] as String?,
        guestToken: j['guest_token'] as String?,
        displayName: j['display_name'] as String,
        avatarUrl: j['avatar_url'] as String?,
        score: j['score'] as int? ?? 0,
        rank: j['rank'] as int?,
        finished: j['finished'] as bool? ?? false,
        joinedAt: DateTime.parse(j['joined_at'] as String).toLocal(),
      );
}

class QuizRoomQuestion {
  final String id;
  final String roomId;
  final int index;
  final String question;
  final List<String> options;
  final int correctIndex;
  final String? explanation;
  final String? reference;

  const QuizRoomQuestion({
    required this.id,
    required this.roomId,
    required this.index,
    required this.question,
    required this.options,
    required this.correctIndex,
    this.explanation,
    this.reference,
  });

  factory QuizRoomQuestion.fromJson(Map<String, dynamic> j) => QuizRoomQuestion(
        id: j['id'] as String,
        roomId: j['room_id'] as String,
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

class QuizRoomAnswer {
  final String id;
  final String roomId;
  final String playerId;
  final int questionIndex;
  final int selectedIndex;
  final bool isCorrect;
  final int timeTakenMs;
  final int points;

  const QuizRoomAnswer({
    required this.id,
    required this.roomId,
    required this.playerId,
    required this.questionIndex,
    required this.selectedIndex,
    required this.isCorrect,
    required this.timeTakenMs,
    required this.points,
  });

  factory QuizRoomAnswer.fromJson(Map<String, dynamic> j) => QuizRoomAnswer(
        id: j['id'] as String,
        roomId: j['room_id'] as String,
        playerId: j['player_id'] as String,
        questionIndex: j['question_index'] as int,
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

class QuizRoomInvite {
  final String id;
  final String roomId;
  final String inviterId;
  final String inviteeId;
  final String inviterName;
  final String status;
  final DateTime createdAt;
  final DateTime? readAt;
  final DateTime? joinedAt;
  final QuizRoom room;

  const QuizRoomInvite({
    required this.id,
    required this.roomId,
    required this.inviterId,
    required this.inviteeId,
    required this.inviterName,
    required this.status,
    required this.createdAt,
    this.readAt,
    this.joinedAt,
    required this.room,
  });

  factory QuizRoomInvite.fromJson(Map<String, dynamic> j) => QuizRoomInvite(
        id: j['id'] as String,
        roomId: j['room_id'] as String,
        inviterId: j['inviter_id'] as String,
        inviteeId: j['invitee_id'] as String,
        inviterName: (j['inviter'] as Map<String, dynamic>?)?['display_name']
                as String? ??
            'Someone',
        status: j['status'] as String? ?? 'pending',
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        readAt: j['read_at'] != null
            ? DateTime.parse(j['read_at'] as String).toLocal()
            : null,
        joinedAt: j['joined_at'] != null
            ? DateTime.parse(j['joined_at'] as String).toLocal()
            : null,
        room: QuizRoom.fromJson(Map<String, dynamic>.from(j['room'] as Map)),
      );

  bool get isRead => readAt != null;
  bool get canJoin => status == 'pending' && room.status == 'lobby';
}
