import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/features/challenge/models/challenge_models.dart';
import 'package:examsaver/features/challenge/providers/challenge_provider.dart';

const me = 'me';
const them = 'them';
final now = DateTime.utc(2024, 6, 1, 12, 0);

ChallengeSession session(
  String id, {
  required String status,
  String challengerId = me,
  String opponentId = them,
  DateTime? startedAt,
  DateTime? expiresAt,
}) =>
    ChallengeSession(
      id: id,
      challengerId: challengerId,
      opponentId: opponentId,
      questionCount: 10,
      timePerQuestion: 15, // 150s total
      status: status,
      currentQuestionIndex: 0,
      startedAt: startedAt,
      expiresAt: expiresAt,
      createdAt: DateTime.utc(2024, 6, 1, 11, 0),
    );

List<String> resumable(List<ChallengeSession> sessions) =>
    filterResumableChallenges(sessions, userId: me, now: now)
        .map((s) => s.id)
        .toList();

void main() {
  test('keeps a challenge I sent that is still waiting', () {
    expect(resumable([session('sent', status: 'pending')]), ['sent']);
  });

  test('drops an invite I received — the inbox card already owns it', () {
    final out = resumable([
      session('received',
          status: 'pending', challengerId: them, opponentId: me),
    ]);

    expect(out, isEmpty);
  });

  test('keeps a running match from either side', () {
    final out = resumable([
      session('i-sent',
          status: 'active',
          startedAt: now.subtract(const Duration(seconds: 30))),
      session('i-received',
          status: 'active',
          challengerId: them,
          opponentId: me,
          startedAt: now.subtract(const Duration(seconds: 30))),
    ]);

    expect(out, ['i-sent', 'i-received']);
  });

  test('drops a match whose clock has already run out', () {
    final out = resumable([
      session('over',
          status: 'active',
          startedAt: now.subtract(const Duration(seconds: 151))),
    ]);

    expect(out, isEmpty);
  });

  test('drops a match with no start time — there is no clock to rejoin', () {
    expect(resumable([session('unstarted', status: 'active')]), isEmpty);
  });

  test('drops an invite whose accept window has closed', () {
    final out = resumable([
      session('stale',
          status: 'pending',
          expiresAt: now.subtract(const Duration(minutes: 1))),
    ]);

    expect(out, isEmpty);
  });
}
