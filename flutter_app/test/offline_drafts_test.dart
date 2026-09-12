import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:examsaver/core/offline/offline_access.dart';
import 'package:examsaver/core/offline/offline_store.dart';
import 'package:examsaver/features/practice/providers/quiz_draft_provider.dart';

QuizDraft draft(String id, {required DateTime at, int index = 0}) =>
    QuizDraft.fromJson({
      'study_set_id': id,
      'current_index': index,
      'total_questions': 10,
      'state': {'answers': <int?>[]},
      'elapsed_seconds': 30,
      'updated_at': at.toUtc().toIso8601String(),
    });

void main() {
  group('reconciling two drafts', () {
    final early = DateTime.utc(2026, 3, 1, 9);
    final late_ = DateTime.utc(2026, 3, 1, 11);

    test('the freshest position wins, wherever it was written', () {
      final local = draft('set', at: late_, index: 7);
      final remote = draft('set', at: early, index: 2);

      // The phone is ahead: the user carried on offline after the last sync.
      expect(newerDraft(local, remote)?.currentIndex, 7);
      // And the reverse — they continued on another device.
      expect(newerDraft(draft('set', at: early, index: 2),
              draft('set', at: late_, index: 7))
          ?.currentIndex, 7);
    });

    test('either side alone is used as-is', () {
      expect(newerDraft(draft('set', at: early), null)?.currentIndex, 0);
      expect(newerDraft(null, draft('set', at: late_))?.currentIndex, 0);
    });

    test('no draft anywhere is no draft', () {
      expect(newerDraft(null, null), isNull);
    });
  });

  group('the local checkpoint', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('drafts_test');
      Hive.init(dir.path);
      await OfflineStore.init(path: dir.path);
      await OfflineStore.clearContent();
      await OfflineAccess.update(true); // premium
    });

    tearDown(() async {
      await Hive.close();
      OfflineStore.resetForTesting();
      await dir.delete(recursive: true);
    });

    test('survives a round trip', () async {
      await OfflineStore.putDraft('set-1', {
        'study_set_id': 'set-1',
        'current_index': 4,
        'total_questions': 12,
        'state': {
          'answers': [0, 2, null]
        },
        'elapsed_seconds': 88,
        'updated_at': DateTime.utc(2026, 3, 1).toIso8601String(),
      });

      final stored = QuizDraft.fromJson(OfflineStore.draft('set-1')!);
      expect(stored.currentIndex, 4);
      expect(stored.totalQuestions, 12);
      expect(stored.elapsedSeconds, 88);
      expect(stored.mcqAnswers, [0, 2, null]);
    });

    test('is removed when the quiz is finished or restarted', () async {
      await OfflineStore.putDraft('set-1', {'study_set_id': 'set-1'});
      await OfflineStore.removeDraft('set-1');
      expect(OfflineStore.draft('set-1'), isNull);
    });

    test('is not written for a plan without offline access', () async {
      await OfflineAccess.update(false);
      await OfflineStore.putDraft('set-1', {'study_set_id': 'set-1'});
      expect(OfflineStore.draft('set-1'), isNull);
    });

    test('is still removable after a downgrade', () async {
      // The draft was written while premium; losing the plan must not strand a
      // finished quiz offering to resume forever.
      await OfflineStore.putDraft('set-1', {'study_set_id': 'set-1'});
      await OfflineAccess.update(false);
      await OfflineStore.removeDraft('set-1');
      expect(OfflineStore.draft('set-1'), isNull);
    });
  });
}
