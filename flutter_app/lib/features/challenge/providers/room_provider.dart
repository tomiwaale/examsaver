import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../models/quiz_room_models.dart';

// ── State ─────────────────────────────────────────────────────────────────────

class RoomState {
  final QuizRoom? room;
  final List<QuizRoomPlayer> players;
  final List<QuizRoomQuestion> questions;
  final Map<int, QuizRoomAnswer> myAnswers; // questionIndex → answer
  final String? myPlayerId;
  final bool loading;
  final String? error;

  const RoomState({
    this.room,
    this.players = const [],
    this.questions = const [],
    this.myAnswers = const {},
    this.myPlayerId,
    this.loading = false,
    this.error,
  });

  RoomState copyWith({
    QuizRoom? room,
    List<QuizRoomPlayer>? players,
    List<QuizRoomQuestion>? questions,
    Map<int, QuizRoomAnswer>? myAnswers,
    String? myPlayerId,
    bool? loading,
    String? error,
    bool clearError = false,
  }) =>
      RoomState(
        room: room ?? this.room,
        players: players ?? this.players,
        questions: questions ?? this.questions,
        myAnswers: myAnswers ?? this.myAnswers,
        myPlayerId: myPlayerId ?? this.myPlayerId,
        loading: loading ?? this.loading,
        error: clearError ? null : error ?? this.error,
      );

  List<QuizRoomPlayer> get sortedPlayers =>
      [...players]..sort((a, b) => b.score.compareTo(a.score));
}

// ── Notifier ──────────────────────────────────────────────────────────────────

class RoomNotifier extends StateNotifier<RoomState> {
  RoomNotifier() : super(const RoomState());

  RealtimeChannel? _channel;
  SupabaseClient get _sb => Supabase.instance.client;

  String get _apiBase =>
      '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/rooms';

  Future<Map<String, String>> _authHeaders() async {
    final token = await BackendAuth.accessToken();
    if (token == null) throw Exception('Not signed in');
    return {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
  }

  // ── Host: create room ──────────────────────────────────────────────────────

  Future<Map<String, String>> createRoom({
    String? topic,
    String? materialId,
    String? materialTitle,
    String? studySetId,
    required int questionCount,
    required int timePerQuestion,
    required int maxPlayers,
  }) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final headers = await _authHeaders();
      final res = await http.post(
        Uri.parse(_apiBase),
        headers: headers,
        body: json.encode({
          'topic': topic,
          'material_id': materialId,
          'material_title': materialTitle,
          // Pins the room to a saved quiz — the backend then serves those
          // exact questions instead of drawing from the bank or generating.
          'study_set_id': studySetId,
          'question_count': questionCount,
          'time_per_question': timePerQuestion,
          'max_players': maxPlayers,
        }),
      );
      if (res.statusCode != 200) {
        throw Exception(_parseError(res.body));
      }
      final data = json.decode(res.body) as Map<String, dynamic>;
      state = state.copyWith(loading: false);
      return {
        'id': data['id'] as String,
        'code': data['code'] as String,
        'share_url': data['share_url'] as String,
      };
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      rethrow;
    }
  }

  // ── Host: start room ───────────────────────────────────────────────────────

  Future<void> startRoom(String code) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final headers = await _authHeaders();
      // Questions are pre-generated while the lobby fills up, so start is
      // normally a fast status flip. The timeout is a safety net for the
      // fallback path where the server has to generate synchronously.
      final res = await http
          .post(
            Uri.parse('$_apiBase/$code/start'),
            headers: headers,
            body: json.encode({'code': code}),
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode != 200) {
        throw Exception(_parseError(res.body));
      }
      state = state.copyWith(loading: false);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      rethrow;
    }
  }

  // ── Host: complete room ────────────────────────────────────────────────────

  Future<void> completeRoom(String code) async {
    try {
      final headers = await _authHeaders();
      await http.post(
        Uri.parse('$_apiBase/$code/complete'),
        headers: headers,
      );
    } catch (_) {
      // Best-effort — clients navigate to results via time expiry anyway.
    }
  }

  // ── Host: cancel room (before it starts) ────────────────────────────────────

  Future<void> cancelRoom(String code) async {
    final headers = await _authHeaders();
    final res = await http.post(
      Uri.parse('$_apiBase/$code/cancel'),
      headers: headers,
    );
    if (res.statusCode != 200) {
      throw Exception(_parseError(res.body));
    }
  }

  // ── Player: join room by code ──────────────────────────────────────────────

  Future<void> joinRoom(String code) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final headers = await _authHeaders();
      final res = await http.post(
        Uri.parse('$_apiBase/$code/join'),
        headers: headers,
      );
      if (res.statusCode != 200) {
        throw Exception(_parseError(res.body));
      }
      final data = json.decode(res.body) as Map<String, dynamic>;
      final room = QuizRoom.fromJson(data['room'] as Map<String, dynamic>);
      state = state.copyWith(
        room: room,
        myPlayerId: data['player_id'] as String,
        loading: false,
      );
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      rethrow;
    }
  }

  // ── Load full room state (used when navigating into lobby/live/results) ────

  Future<void> loadRoom(String code) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final headers = await _authHeaders();
      final res = await http.get(
        Uri.parse('$_apiBase/$code'),
        headers: headers,
      );
      if (res.statusCode != 200) {
        throw Exception(_parseError(res.body));
      }
      final data = json.decode(res.body) as Map<String, dynamic>;
      final room = QuizRoom.fromJson(data['room'] as Map<String, dynamic>);
      final players = (data['players'] as List)
          .map((p) => QuizRoomPlayer.fromJson(p as Map<String, dynamic>))
          .toList();
      final questions = (data['questions'] as List)
          .map((q) => QuizRoomQuestion.fromJson(q as Map<String, dynamic>))
          .toList();
      final myPlayerId = data['my_player_id'] as String?;

      // Load my existing answers from DB
      final myAnswers = <int, QuizRoomAnswer>{};
      if (myPlayerId != null && questions.isNotEmpty) {
        final rows = await _sb
            .from('quiz_room_answers')
            .select()
            .eq('room_id', room.id)
            .eq('player_id', myPlayerId);
        for (final row in rows as List) {
          final answer = QuizRoomAnswer.fromJson(row as Map<String, dynamic>);
          myAnswers[answer.questionIndex] = answer;
        }
      }

      state = state.copyWith(
        room: room,
        players: players,
        questions: questions,
        myAnswers: myAnswers,
        myPlayerId: myPlayerId,
        loading: false,
      );

      await unsubscribe();
      _subscribe(room.id);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  // ── Submit answer ──────────────────────────────────────────────────────────

  Future<void> submitAnswer({
    required String roomCode,
    required QuizRoomQuestion question,
    required int selectedIndex,
    required int timeTakenMs,
  }) async {
    final myPlayerId = state.myPlayerId;
    final room = state.room;
    if (myPlayerId == null || room == null) return;
    if (state.myAnswers.containsKey(question.index)) return; // already answered

    final isCorrect = selectedIndex == question.correctIndex;
    final points = QuizRoomAnswer.calcPoints(
      isCorrect,
      timeTakenMs,
      room.timePerQuestion,
    );

    // Optimistic local update
    final tempAnswer = QuizRoomAnswer(
      id: '',
      roomId: room.id,
      playerId: myPlayerId,
      questionIndex: question.index,
      selectedIndex: selectedIndex,
      isCorrect: isCorrect,
      timeTakenMs: timeTakenMs,
      points: points,
    );
    state = state.copyWith(
      myAnswers: {...state.myAnswers, question.index: tempAnswer},
    );

    try {
      final headers = await _authHeaders();
      await http.post(
        Uri.parse('$_apiBase/$roomCode/answer'),
        headers: headers,
        body: json.encode({
          'player_id': myPlayerId,
          'question_index': question.index,
          'selected_index': selectedIndex,
          'time_taken_ms': timeTakenMs,
          'time_limit_seconds': room.timePerQuestion,
        }),
      );
    } catch (_) {
      // Answer recorded locally; server will reconcile on next load.
    }
  }

  // ── Realtime subscription ──────────────────────────────────────────────────

  void _subscribe(String roomId) {
    _channel = _sb.channel('quiz_room:$roomId')
      // Room status changes (lobby → active → completed)
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'quiz_rooms',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'id',
          value: roomId,
        ),
        callback: (payload) async {
          final updated = QuizRoom.fromJson(
            Map<String, dynamic>.from(payload.newRecord),
          );
          // When room goes active, fetch questions
          if (updated.status == 'active' && state.questions.isEmpty) {
            final rows = await _sb
                .from('quiz_room_questions')
                .select()
                .eq('room_id', roomId)
                .order('index');
            final questions = (rows as List)
                .map(
                    (r) => QuizRoomQuestion.fromJson(r as Map<String, dynamic>))
                .toList();
            state = state.copyWith(room: updated, questions: questions);
          } else {
            state = state.copyWith(room: updated);
          }
        },
      )
      // Player joins / score updates
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'quiz_room_players',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'room_id',
          value: roomId,
        ),
        callback: (payload) {
          final player = QuizRoomPlayer.fromJson(
            Map<String, dynamic>.from(payload.newRecord),
          );
          final already = state.players.any((p) => p.id == player.id);
          if (!already) {
            state = state.copyWith(players: [...state.players, player]);
          }
        },
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'quiz_room_players',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'room_id',
          value: roomId,
        ),
        callback: (payload) {
          final updated = QuizRoomPlayer.fromJson(
            Map<String, dynamic>.from(payload.newRecord),
          );
          final players = state.players.map((p) {
            return p.id == updated.id ? updated : p;
          }).toList();
          state = state.copyWith(players: players);
        },
      )
      // Answers — update live leaderboard for other players
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'quiz_room_answers',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'room_id',
          value: roomId,
        ),
        callback: (payload) {
          final answer = QuizRoomAnswer.fromJson(
            Map<String, dynamic>.from(payload.newRecord),
          );
          // Track our own answers that come back from the server
          if (answer.playerId == state.myPlayerId &&
              !state.myAnswers.containsKey(answer.questionIndex)) {
            state = state.copyWith(
              myAnswers: {...state.myAnswers, answer.questionIndex: answer},
            );
          }
        },
      )
      ..subscribe();
  }

  Future<void> unsubscribe() async {
    if (_channel != null) {
      await _channel!.unsubscribe();
      _channel = null;
    }
  }

  Future<void> reset() async {
    await unsubscribe();
    state = const RoomState();
  }

  String _parseError(String body) {
    try {
      final decoded = json.decode(body) as Map<String, dynamic>;
      return (decoded['detail'] ?? decoded['message'] ?? body).toString();
    } catch (_) {
      return body;
    }
  }

  @override
  void dispose() {
    unsubscribe();
    super.dispose();
  }
}

// ── Provider ──────────────────────────────────────────────────────────────────

final roomProvider = StateNotifierProvider<RoomNotifier, RoomState>(
  (_) => RoomNotifier(),
);
