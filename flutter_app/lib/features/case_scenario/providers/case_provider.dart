/// State and API for clinical case scenarios.
///
/// A StateNotifier rather than the chat screen's local `setState`: a session
/// runs across six phases, survives being backgrounded on a ward, and is
/// resumed from the server rather than rebuilt from the widget tree.
///
/// The client holds no marks. It never asks for the coverage map and the
/// backend never sends one until the report — knowing you have not been
/// credited for "asked about the scrotum" tells you to go and examine the
/// scrotum.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../practice/providers/study_set_provider.dart'
    show AiBusyException, GenerationTimeoutException, UpgradeRequiredException;
import '../models/case_models.dart';

String get _base => '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}';

/// A clerking turn runs the matcher, sometimes a classifier and sometimes a
/// renderer. Generous, because the alternative is timing out a turn the server
/// is about to answer and losing the student's question.
const _turnTimeout = Duration(seconds: 90);

/// Listing and bookkeeping — a single query, never seconds.
const _quickTimeout = Duration(seconds: 30);

/// The consultant runs on a heavier model and may react then ask.
const _vivaTimeout = Duration(seconds: 120);

Future<dynamic> _send(
  String method,
  String path, {
  Map<String, dynamic>? body,
  Duration timeout = _quickTimeout,
}) async {
  final uri = Uri.parse('$_base$path');

  final http.Response response;
  try {
    response = await BackendAuth.send((token) {
      final headers = {
        'Content-Type': 'application/json',
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      };
      return (method == 'GET'
              ? http.get(uri, headers: headers)
              : http.post(uri, headers: headers, body: jsonEncode(body ?? {})))
          .timeout(timeout);
    });
  } on TimeoutException {
    throw const GenerationTimeoutException();
  }

  // Quota. The backend's `reason` maps straight onto a paywall screen, so the
  // copy a student reads is the copy the server wrote.
  if (response.statusCode == 402) {
    try {
      final detail = (jsonDecode(response.body) as Map)['detail'] as Map? ?? {};
      throw UpgradeRequiredException(
        reason: detail['reason'] as String? ?? 'clinical_case_limit',
        message: detail['message'] as String? ?? 'Upgrade required.',
        requiredPlan: detail['required_plan'] as String? ?? 'premium',
      );
    } catch (e) {
      if (e is UpgradeRequiredException) rethrow;
      throw const UpgradeRequiredException(
          reason: 'clinical_case_limit', message: 'Upgrade required.');
    }
  }

  if (response.statusCode == 503) {
    String message = 'The case engine is busy. Try again in a moment.';
    var retryAfter = 30;
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['detail'] is String) message = data['detail'] as String;
      if (data['retry_after'] is int) retryAfter = data['retry_after'] as int;
    } catch (_) {
      // Never surface a raw body.
    }
    throw AiBusyException(message: message, retryAfterSeconds: retryAfter);
  }

  // 409 is a real state, not a failure: the case is under review, or the
  // session has already finished. Worth its own message.
  if (response.statusCode == 409) {
    String message = 'This case is not available right now.';
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['detail'] is String) message = data['detail'] as String;
    } catch (_) {}
    throw CaseUnavailableException(message);
  }

  if (response.statusCode != 200) {
    throw Exception('Server error ${response.statusCode}: ${response.body}');
  }
  return jsonDecode(response.body);
}

/// The case is published but temporarily unusable, or the session is over.
class CaseUnavailableException implements Exception {
  final String message;
  const CaseUnavailableException(this.message);
  @override
  String toString() => message;
}

// ── The catalogue ────────────────────────────────────────────────────────────

/// Published cases. Returns `[]` rather than throwing when the library is
/// empty, which is the normal state until a doctor has signed one off.
///
/// Debug builds ask for dev fixtures as well, so the feature can be worked on
/// before the first case is signed off. Two independent locks sit on that:
/// `kDebugMode` means a release build never sends the flag at all, and the
/// server ignores it for anyone who is not an admin. Neither alone would be
/// enough — a debug APK does get shared around.
final caseLibraryProvider = FutureProvider<List<CaseSummary>>((ref) async {
  const path = kDebugMode ? '/cases/?include_fixtures=true' : '/cases/';
  final data = await _send('GET', path) as List;
  return data
      .map((e) => CaseSummary.fromJson((e as Map).cast<String, dynamic>()))
      .toList();
});

/// Sessions this student has run, newest first. Drives "resume where you left
/// off" and the history list.
final caseHistoryProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final data = await _send('GET', '/cases/sessions') as List;
  return data.map((e) => (e as Map).cast<String, dynamic>()).toList();
});

// ── One live session ─────────────────────────────────────────────────────────

class CaseSessionState {
  final CaseSession? session;
  final bool busy;
  final String? error;

  /// Rubric labels credited by the last utterance, shown as a chip and then
  /// cleared. The only moment a student learns a mark landed.
  final List<String> justCredited;

  final VivaTurn? viva;

  const CaseSessionState({
    this.session,
    this.busy = false,
    this.error,
    this.justCredited = const [],
    this.viva,
  });

  CaseSessionState copyWith({
    CaseSession? session,
    bool? busy,
    String? error,
    List<String>? justCredited,
    VivaTurn? viva,
    bool clearError = false,
  }) =>
      CaseSessionState(
        session: session ?? this.session,
        busy: busy ?? this.busy,
        error: clearError ? null : (error ?? this.error),
        justCredited: justCredited ?? this.justCredited,
        viva: viva ?? this.viva,
      );
}

class CaseSessionNotifier extends StateNotifier<CaseSessionState> {
  CaseSessionNotifier() : super(const CaseSessionState());

  static const _uuid = Uuid();

  /// Begin, or rejoin the session this device already paid for.
  ///
  /// `clientSessionId` is generated once per attempt and sent every time: a
  /// retry over hospital wifi returns the existing session rather than minting
  /// a second one and burning a second case from the monthly quota.
  Future<void> start(String caseId, {String? clientSessionId}) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final data = await _send(
        'POST',
        '/cases/$caseId/start',
        body: {'client_session_id': clientSessionId ?? _uuid.v4()},
        timeout: _turnTimeout,
      ) as Map<String, dynamic>;
      state = CaseSessionState(session: CaseSession.fromJson(data));
    } catch (e) {
      state = state.copyWith(busy: false, error: e.toString());
      rethrow;
    }
  }

  /// Rehydrate from the server. Everything needed to carry on lives there.
  Future<void> resume(String sessionId) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final data = await _send('GET', '/cases/sessions/$sessionId')
          as Map<String, dynamic>;
      state = CaseSessionState(session: CaseSession.fromJson(data));
    } catch (e) {
      state = state.copyWith(busy: false, error: e.toString());
      rethrow;
    }
  }

  /// Say something to the patient.
  ///
  /// The student's line is appended optimistically so the transcript never
  /// lags their own voice; the reply replaces the pending state when it lands.
  Future<CaseTurnResult?> say(String utterance) async {
    final current = state.session;
    if (current == null || state.busy) return null;

    final pending = [
      ...current.turns,
      CaseTurn(role: 'student', phase: current.phase, content: utterance),
    ];
    state = state.copyWith(
      session: current.copyWith(turns: pending),
      busy: true,
      justCredited: const [],
      clearError: true,
    );

    try {
      final data = await _send(
        'POST',
        '/cases/sessions/${current.sessionId}/turn',
        body: {'utterance': utterance, 'client_turn_id': _uuid.v4()},
        timeout: _turnTimeout,
      ) as Map<String, dynamic>;
      final result = CaseTurnResult.fromJson(data);

      state = state.copyWith(
        session: current.copyWith(
          phase: result.phase,
          turnCount: current.turnCount + 1,
          turns: [
            ...pending,
            CaseTurn(
              role: result.who,
              phase: result.phase,
              content: result.reply,
              renderSource: result.replySource,
            ),
          ],
        ),
        busy: false,
        justCredited: result.credited,
      );
      return result;
    } catch (e) {
      // Drop the optimistic line: it was never scored, and leaving it would
      // tell the student they asked something the server never heard.
      state = state.copyWith(
        session: current,
        busy: false,
        error: e.toString(),
      );
      rethrow;
    }
  }

  /// Move to another section of the proforma.
  ///
  /// The tapped twin of saying "let's move on". [phase] null means the next
  /// section; naming one allows going back, because a student who remembers a
  /// question two minutes late should be able to file it where it belongs.
  ///
  /// Nothing is scored here and nothing is gated by it — the patient answers
  /// whatever is asked, whichever section is open.
  Future<void> setPhase({String? phase}) async {
    final current = state.session;
    if (current == null) return;

    state = state.copyWith(busy: true, clearError: true);
    try {
      final data = await _send(
        'POST',
        '/cases/sessions/${current.sessionId}/phase',
        body: {
          if (phase != null) 'phase': phase,
          'client_turn_id': _uuid.v4(),
        },
      ) as Map<String, dynamic>;
      final result = CaseTurnResult.fromJson(data);

      state = state.copyWith(
        session: current.copyWith(
          phase: result.phase,
          turns: result.advanced
              ? [
                  ...current.turns,
                  CaseTurn(
                    role: result.who,
                    phase: result.phase,
                    content: result.reply,
                    renderSource: result.replySource,
                  ),
                ]
              : current.turns,
        ),
        busy: false,
      );
    } catch (e) {
      state = state.copyWith(busy: false, error: e.toString());
      rethrow;
    }
  }

  /// Record a free-text answer the judge will rule on — the differential and
  /// the management plan arrive this way. Nothing is marked yet.
  Future<void> submit(String itemId, String answer) async {
    final current = state.session;
    if (current == null) return;
    await _send(
      'POST',
      '/cases/sessions/${current.sessionId}/submit',
      body: {'item_id': itemId, 'answer': answer, 'client_turn_id': _uuid.v4()},
    );
  }

  /// Present the case. The viva is planned here, once, and stored server-side.
  Future<VivaTurn?> present(String summary) async {
    final current = state.session;
    if (current == null) return null;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final data = await _send(
        'POST',
        '/cases/sessions/${current.sessionId}/present',
        body: {'summary': summary, 'client_turn_id': _uuid.v4()},
        timeout: _vivaTimeout,
      ) as Map<String, dynamic>;
      final viva = VivaTurn.fromJson(data);
      state = state.copyWith(
        session: current.copyWith(phase: viva.phase, turns: [
          ...current.turns,
          CaseTurn(role: 'student', phase: 'presentation', content: summary),
          CaseTurn(
              role: 'consultant', phase: viva.phase, content: viva.consultant),
        ]),
        busy: false,
        viva: viva,
      );
      return viva;
    } catch (e) {
      state = state.copyWith(busy: false, error: e.toString());
      rethrow;
    }
  }

  /// Answer the consultant, and hear the next question.
  Future<VivaTurn?> answerViva(String answer) async {
    final current = state.session;
    if (current == null || state.busy) return null;

    final pending = [
      ...current.turns,
      CaseTurn(role: 'student', phase: 'viva', content: answer),
    ];
    state = state.copyWith(
        session: current.copyWith(turns: pending), busy: true, clearError: true);

    try {
      final data = await _send(
        'POST',
        '/cases/sessions/${current.sessionId}/viva',
        body: {'answer': answer, 'client_turn_id': _uuid.v4()},
        timeout: _vivaTimeout,
      ) as Map<String, dynamic>;
      final viva = VivaTurn.fromJson(data);
      state = state.copyWith(
        session: current.copyWith(phase: viva.phase, turns: [
          ...pending,
          CaseTurn(
              role: 'consultant', phase: viva.phase, content: viva.consultant),
        ]),
        busy: false,
        viva: viva,
      );
      return viva;
    } catch (e) {
      state = state.copyWith(session: current, busy: false, error: e.toString());
      rethrow;
    }
  }

  /// Judge and score. Idempotent server-side — a second call returns the
  /// existing card rather than re-rolling every judged item.
  Future<void> finish() async {
    final current = state.session;
    if (current == null) return;
    state = state.copyWith(busy: true, clearError: true);
    try {
      await _send('POST', '/cases/sessions/${current.sessionId}/finish',
          timeout: _vivaTimeout);
      state = state.copyWith(
          session: current.copyWith(phase: 'report', status: 'completed'),
          busy: false);
    } catch (e) {
      state = state.copyWith(busy: false, error: e.toString());
      rethrow;
    }
  }

  Future<void> abandon() async {
    final current = state.session;
    if (current == null) return;
    try {
      await _send('POST', '/cases/sessions/${current.sessionId}/abandon');
    } finally {
      state = const CaseSessionState();
    }
  }

  RealtimeChannel? _turnFeed;

  /// Follow the transcript while a voice session runs.
  ///
  /// In a voice session the app is not the one writing turns — the LiveKit
  /// worker is, from another process — so there is nothing local to render.
  /// This subscribes to the same rows the mark is computed from, which removes
  /// the possibility of the screen and the score disagreeing.
  void followTurns(String sessionId) {
    if (_turnFeed != null) return;
    _turnFeed = Supabase.instance.client
        .channel('case_turns:$sessionId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'clinical_case_turns',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'session_id',
            value: sessionId,
          ),
          callback: (payload) {
            final current = state.session;
            if (current == null) return;
            final turn = CaseTurn.fromJson(payload.newRecord);
            // The worker and an optimistic local append can both produce the
            // same student line. Match on id where we have one, and otherwise
            // on the text, so a turn is never shown twice.
            final already = current.turns.any((t) =>
                (turn.id != null && t.id == turn.id) ||
                (t.role == turn.role && t.content == turn.content));
            if (already) return;
            state = state.copyWith(
              session: current.copyWith(
                turns: [...current.turns, turn],
                phase: turn.phase.isEmpty ? current.phase : turn.phase,
              ),
            );
          },
        )
        .subscribe();
  }

  Future<void> stopFollowing() async {
    final channel = _turnFeed;
    _turnFeed = null;
    if (channel != null) {
      await Supabase.instance.client.removeChannel(channel);
    }
  }

  @override
  void dispose() {
    unawaited(stopFollowing());
    super.dispose();
  }

  void clear() => state = const CaseSessionState();
}

final caseSessionProvider =
    StateNotifierProvider<CaseSessionNotifier, CaseSessionState>(
        (ref) => CaseSessionNotifier());

// ── Voice ────────────────────────────────────────────────────────────────────

/// A LiveKit room token for one session.
///
/// The app never holds a LiveKit secret. This returns a short-lived JWT scoped
/// to one room, and the server checks ownership before minting it — that check
/// is the only thing between a student and someone else's clerking, because the
/// worker trusts whatever room it is dispatched into.
class VoiceGrant {
  final String url;
  final String token;
  final String room;

  /// What the recogniser was primed with, echoed back so a student disputing a
  /// misheard question can see the vocabulary we boosted.
  final List<String> keyterms;

  const VoiceGrant({
    required this.url,
    required this.token,
    required this.room,
    this.keyterms = const [],
  });

  factory VoiceGrant.fromJson(Map<String, dynamic> j) => VoiceGrant(
        url: j['url'] as String,
        token: j['token'] as String,
        room: j['room'] as String? ?? '',
        keyterms: (j['keyterms'] as List?)?.cast<String>() ?? const [],
      );
}

/// Voice is unavailable on this server — no LiveKit configured.
class VoiceUnavailableException implements Exception {
  const VoiceUnavailableException();
  @override
  String toString() => 'Voice is not available yet.';
}

/// [act] picks which examination to join: `clerk` for the patient, `viva` for
/// the consultant. They are separate LiveKit rooms on purpose — a room
/// dispatches its agent once, when it is created, so rejoining the clerking
/// room for the viva would put the student in a room whose agent has left.
Future<VoiceGrant> fetchVoiceGrant(String sessionId,
    {String act = 'clerk'}) async {
  try {
    final data = await _send('POST', '/voice/token/$sessionId?act=$act')
        as Map<String, dynamic>;
    return VoiceGrant.fromJson(data);
  } on CaseUnavailableException {
    rethrow;
  } catch (e) {
    // A 503 here means the server has no LiveKit keys, which is a deployment
    // state rather than a fault the student can act on.
    if (e is AiBusyException) throw const VoiceUnavailableException();
    rethrow;
  }
}

/// The debrief, fetched once the session is scored.
final caseReportProvider =
    FutureProvider.family<CaseReport, String>((ref, sessionId) async {
  final data = await _send('GET', '/cases/sessions/$sessionId/report',
      timeout: _vivaTimeout) as Map<String, dynamic>;
  return CaseReport.fromJson(data);
});
