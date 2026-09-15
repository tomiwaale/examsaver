import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:examsaver/core/offline/connectivity.dart';
import 'package:examsaver/core/offline/offline_access.dart';
import 'package:examsaver/core/offline/offline_read.dart';
import 'package:examsaver/core/offline/offline_store.dart';
import 'package:examsaver/features/practice/services/library_sync.dart';

/// The speed cache and the offline entitlement are two different things, and
/// the split is easy to collapse by accident.
///
/// Every read used to await the network even when an identical answer sat in
/// Hive, and nothing was written to Hive at all unless the user was premium —
/// so a free user watched a shimmer on every screen, every app open. The fix
/// separates *paint fast* (everyone) from *work with no connection* (premium).
///
/// What must stay true:
///   - list metadata is cached for everyone, so any user can paint instantly;
///   - deck contents, reviews, drafts and document text stay premium;
///   - a free user with no network still gets a real error, not a silently
///     stale screen pretending to be live.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('speed_cache_test');
    Hive.init(dir.path);
    await OfflineStore.init(path: dir.path);
    await OfflineStore.clearContent();
    ConnectivityService.reportReachable();
  });

  tearDown(() async {
    ConnectivityService.reportReachable();
    await Hive.close();
    OfflineStore.resetForTesting();
    await dir.delete(recursive: true);
  });

  group('what a free user caches', () {
    setUp(() async => OfflineAccess.update(false));

    test('list metadata is written without the entitlement', () async {
      await OfflineStore.putList(kMaterialsList, [
        {'id': 'm1', 'title': 'Organic Chemistry'},
      ]);

      final rows = OfflineStore.list(kMaterialsList);
      expect(rows, isNotNull, reason: 'a free user must get a warm start');
      expect(rows!.single['title'], 'Organic Chemistry');
    });

    test('deck contents are still premium', () async {
      await OfflineStore.putStudySet({
        'id': 's1',
        'items': [
          {'id': 'c1', 'front': 'Q', 'back': 'A'},
        ],
      });

      expect(
        OfflineStore.studySet('s1'),
        isNull,
        reason: 'caching a full deck for a free user gives away offline study',
      );
    });
  });

  group('what the entitlement adds', () {
    setUp(() async => OfflineAccess.update(true));

    test('deck contents are cached once premium', () async {
      await OfflineStore.putStudySet({
        'id': 's1',
        'items': [
          {'id': 'c1', 'front': 'Q', 'back': 'A'},
        ],
      });

      expect(OfflineStore.studySet('s1'), isNotNull);
    });
  });

  group('cacheFirst', () {
    test('hands back the cached value without waiting for the network',
        () async {
      await OfflineAccess.update(false);
      await OfflineStore.putList(kMaterialsList, [
        {'id': 'm1'},
      ]);

      var networkFinished = false;
      final read = cacheFirst<List<Map<String, dynamic>>>(
        online: () async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          networkFinished = true;
          return [
            {'id': 'm2'},
          ];
        },
        cached: () => OfflineStore.list(kMaterialsList),
      );

      // The whole point: something to draw before the server has answered.
      expect(read.cached, isNotNull);
      expect(read.cached!.single['id'], 'm1');
      expect(networkFinished, isFalse);

      expect((await read.fresh).single['id'], 'm2');
      expect(networkFinished, isTrue);
    });

    test('reports no cache on a first run so the caller waits properly',
        () async {
      final read = cacheFirst<List<Map<String, dynamic>>>(
        online: () async => [
          {'id': 'm1'},
        ],
        cached: () => OfflineStore.list('never-written'),
      );

      expect(read.cached, isNull);
      expect((await read.fresh).single['id'], 'm1');
    });

    test('a free user offline still gets the error, not stale data', () async {
      await OfflineAccess.update(false);
      await OfflineStore.putList(kMaterialsList, [
        {'id': 'm1'},
      ]);
      ConnectivityService.reportUnreachable();

      final read = cacheFirst<List<Map<String, dynamic>>>(
        online: () async => throw const SocketException('offline'),
        cached: () => OfflineStore.list(kMaterialsList),
      );

      // The cached value is offered for an instant first paint...
      expect(read.cached, isNotNull);
      // ...but it does not stand in for a server the user cannot reach. That
      // substitution is what premium pays for.
      await expectLater(read.fresh, throwsA(isA<SocketException>()));
    });

    test('a premium user offline is served from the cache instead', () async {
      await OfflineAccess.update(true);
      await OfflineStore.putList(kMaterialsList, [
        {'id': 'm1'},
      ]);
      ConnectivityService.reportUnreachable();

      final read = cacheFirst<List<Map<String, dynamic>>>(
        online: () async => throw const SocketException('offline'),
        cached: () => OfflineStore.list(kMaterialsList),
      );

      expect((await read.fresh).single['id'], 'm1');
    });
  });
}
