import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:examsaver/core/offline/connectivity.dart';
import 'package:examsaver/core/offline/offline_access.dart';
import 'package:examsaver/core/offline/offline_store.dart';
import 'package:examsaver/features/practice/services/library_sync.dart';

/// Pinning is a promise to keep a set on the device even once it falls out of
/// the recent window. The cases that matter are what happens when the promise
/// is made with no connection, and what unpinning does and does not delete.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pinning_test');
    Hive.init(dir.path);
    await OfflineStore.init(path: dir.path);
    await OfflineStore.clearContent();
    await OfflineAccess.update(true);
    ConnectivityService.reportReachable();
  });

  tearDown(() async {
    ConnectivityService.reportReachable();
    await Hive.close();
    OfflineStore.resetForTesting();
    await dir.delete(recursive: true);
  });

  test('a pin is remembered', () async {
    expect(OfflineStore.isPinned('set-1'), isFalse);
    await OfflineStore.setPinned('set-1', true);
    expect(OfflineStore.isPinned('set-1'), isTrue);
    expect(OfflineStore.pinnedSetIds, {'set-1'});
  });

  test('pinning the same set twice is not two pins', () async {
    await OfflineStore.setPinned('set-1', true);
    await OfflineStore.setPinned('set-1', true);
    expect(OfflineStore.pinnedSetIds, hasLength(1));
  });

  test('unpinning removes only that set', () async {
    await OfflineStore.setPinned('set-1', true);
    await OfflineStore.setPinned('set-2', true);
    await OfflineStore.setPinned('set-1', false);
    expect(OfflineStore.pinnedSetIds, {'set-2'});
  });

  test('pinning an already-cached set needs no network', () async {
    await OfflineStore.putStudySet({
      'id': 'set-1',
      'type': 'mcq',
      'items': [
        {'question': 'q', 'options': <String>[], 'correct_index': 0}
      ],
    });

    expect(await LibrarySync.pin('set-1'), isTrue);
    expect(OfflineStore.isPinned('set-1'), isTrue);
  });

  test('a pin taken offline sticks, even though nothing downloads yet',
      () async {
    ConnectivityService.reportUnreachable();

    // False is the honest answer — the set is not on the device — but the
    // promise is recorded so the next sync fetches it.
    expect(await LibrarySync.pin('set-1'), isFalse);
    expect(OfflineStore.isPinned('set-1'), isTrue);
  });

  test('unpinning withdraws the promise without deleting the copy', () async {
    await OfflineStore.putStudySet({'id': 'set-1', 'type': 'mcq', 'items': []});
    await LibrarySync.pin('set-1');

    await LibrarySync.unpin('set-1');

    expect(OfflineStore.isPinned('set-1'), isFalse);
    // Still cached: the user withdrew a guarantee, not a set they may be
    // halfway through.
    expect(OfflineStore.studySet('set-1'), isNotNull);
  });

  test('a downgrade drops the content but keeps the intent', () async {
    await OfflineStore.setPinned('set-1', true);
    await OfflineStore.clearContent();

    // Re-subscribing should restore what they had chosen, so the pin stays.
    expect(OfflineStore.studySet('set-1'), isNull);
    expect(OfflineStore.isPinned('set-1'), isTrue);
  });

  test('clearing from Settings drops the intent too', () async {
    await OfflineStore.setPinned('set-1', true);
    await OfflineStore.setMaterialPinned('mat-1', true);

    await OfflineStore.clearContent();
    await OfflineStore.clearPins();

    // Otherwise the next sync would download everything they just cleared.
    expect(OfflineStore.isPinned('set-1'), isFalse);
    expect(OfflineStore.isMaterialPinned('mat-1'), isFalse);
  });
}
