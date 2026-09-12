import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:examsaver/core/offline/offline_access.dart';
import 'package:examsaver/core/offline/offline_store.dart';

/// Document text is the only part of the offline cache big enough to need a
/// budget, so these cases are about what gets thrown away and what never does.
String text(int bytes) => 'x' * bytes;

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('documents_test');
    Hive.init(dir.path);
    await OfflineStore.init(path: dir.path);
    await OfflineStore.clearContent();
    await OfflineStore.clearPins();
    await OfflineAccess.update(true);
    // Small enough to fill deliberately; the rules under test are the same.
    OfflineStore.materialTextBudgetBytes = 1000;
    OfflineStore.maxMaterialTextBytes = 600;
  });

  tearDown(() async {
    await Hive.close();
    OfflineStore.resetForTesting();
    await dir.delete(recursive: true);
  });

  test('a document is kept and read back whole', () async {
    expect(await OfflineStore.putMaterialText('m1', 'my lecture notes'), isTrue);
    expect(OfflineStore.materialText('m1'), 'my lecture notes');
    expect(OfflineStore.hasMaterialText('m1'), isTrue);
  });

  test('a document larger than the per-item cap is refused, not truncated',
      () async {
    // Truncating someone's notes would be worse than declining to keep them:
    // they would never know which half they were reading.
    expect(await OfflineStore.putMaterialText('huge', text(700)), isFalse);
    expect(OfflineStore.hasMaterialText('huge'), isFalse);
  });

  test('going over budget evicts the coldest document first', () async {
    await OfflineStore.putMaterialText('oldest', text(400));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await OfflineStore.putMaterialText('middle', text(400));
    await Future<void>.delayed(const Duration(milliseconds: 5));

    // Budget is 1000; this third one pushes the total to 1200.
    await OfflineStore.putMaterialText('newest', text(400));

    expect(OfflineStore.hasMaterialText('oldest'), isFalse);
    expect(OfflineStore.hasMaterialText('middle'), isTrue);
    expect(OfflineStore.hasMaterialText('newest'), isTrue);
  });

  test('reading a document keeps it alive', () async {
    await OfflineStore.putMaterialText('a', text(400));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await OfflineStore.putMaterialText('b', text(400));
    await Future<void>.delayed(const Duration(milliseconds: 5));

    // Going back to the oldest one makes it the most recently read, so the
    // one the user has ignored should be the one to go.
    OfflineStore.materialText('a');
    await Future<void>.delayed(const Duration(milliseconds: 5));

    await OfflineStore.putMaterialText('c', text(400));

    expect(OfflineStore.hasMaterialText('a'), isTrue);
    expect(OfflineStore.hasMaterialText('b'), isFalse);
    expect(OfflineStore.hasMaterialText('c'), isTrue);
  });

  test('a pinned document is never evicted', () async {
    await OfflineStore.setMaterialPinned('kept', true);
    await OfflineStore.putMaterialText('kept', text(400));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await OfflineStore.putMaterialText('spare', text(400));
    await Future<void>.delayed(const Duration(milliseconds: 5));

    await OfflineStore.putMaterialText('newest', text(400));

    // 'kept' is the coldest, so without the pin it would have gone first.
    expect(OfflineStore.hasMaterialText('kept'), isTrue);
    expect(OfflineStore.hasMaterialText('spare'), isFalse);
  });

  test('reports what it is holding, for the Settings readout', () async {
    await OfflineStore.putMaterialText('m1', text(300));
    await OfflineStore.putMaterialText('m2', text(200));

    final counts = OfflineStore.counts;
    expect(counts.documents, 2);
    expect(counts.textBytes, 500);
  });

  test('clearing the library leaves nothing behind to report', () async {
    await OfflineStore.putMaterialText('m1', text(300));
    await OfflineStore.clearContent();

    expect(OfflineStore.hasMaterialText('m1'), isFalse);
    // The size index is kept apart from the payloads, so it has to be cleared
    // with them or Settings would report documents that no longer exist.
    expect(OfflineStore.counts.documents, 0);
    expect(OfflineStore.counts.textBytes, 0);
  });

  test('a removed document stops counting toward the budget', () async {
    await OfflineStore.putMaterialText('m1', text(300));
    await OfflineStore.removeMaterialText('m1');

    expect(OfflineStore.counts.documents, 0);
    expect(OfflineStore.counts.textBytes, 0);
  });

  test('nothing is kept for a plan without offline access', () async {
    await OfflineAccess.update(false);
    expect(await OfflineStore.putMaterialText('m1', 'notes'), isFalse);
    expect(OfflineStore.hasMaterialText('m1'), isFalse);
  });
}
