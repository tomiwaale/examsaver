import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:examsaver/core/offline/connectivity.dart';
import 'package:examsaver/core/offline/offline_access.dart';
import 'package:examsaver/core/offline/outbox.dart';
import 'package:examsaver/shared/widgets/offline_banner.dart';

/// The banner is the only place the app admits it is offline, so the thing
/// worth pinning is what it promises: it must not tell a user their library is
/// waiting for them when their plan never cached one.
Future<void> pumpBanner(WidgetTester tester, {bool reduceMotion = false}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: const MaterialApp(
        home: Scaffold(
          body: Column(children: [Spacer(), OfflineBanner()]),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() async {
    ConnectivityService.isOnline.value = true;
    Outbox.pendingCount.value = 0;
    await OfflineAccess.update(false);
  });

  tearDown(() {
    ConnectivityService.isOnline.value = true;
    Outbox.pendingCount.value = 0;
  });

  testWidgets('says nothing when online with an empty queue', (tester) async {
    await pumpBanner(tester);
    expect(find.textContaining("offline"), findsNothing);
    expect(find.textContaining('Saving'), findsNothing);
  });

  testWidgets('tells a premium user their library is there', (tester) async {
    await OfflineAccess.update(true);
    ConnectivityService.isOnline.value = false;
    await pumpBanner(tester);

    expect(find.text("You're offline — your library is ready"), findsOneWidget);
  });

  testWidgets('promises a free user nothing it cannot deliver', (tester) async {
    // No entitlement means nothing was cached, so the shorter copy is the only
    // honest one.
    ConnectivityService.isOnline.value = false;
    await pumpBanner(tester);

    expect(find.text("You're offline"), findsOneWidget);
    expect(find.textContaining('library is ready'), findsNothing);
  });

  testWidgets('counts down queued work while it sends', (tester) async {
    Outbox.pendingCount.value = 3;
    await pumpBanner(tester);

    expect(find.text('Saving your offline study'), findsOneWidget);
    expect(find.text('3 left'), findsOneWidget);

    Outbox.pendingCount.value = 1;
    await tester.pump();
    expect(find.text('1 left'), findsOneWidget);
  });

  testWidgets('confirms once the queue drains, then gets out of the way',
      (tester) async {
    Outbox.pendingCount.value = 2;
    await pumpBanner(tester);
    expect(find.text('Saving your offline study'), findsOneWidget);

    Outbox.pendingCount.value = 0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Your offline study is saved'), findsOneWidget);

    // The confirmation is transient — it must not become permanent furniture.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Your offline study is saved'), findsNothing);
  });

  testWidgets('an empty queue on first build is not a completion',
      (tester) async {
    // Nothing was ever pending, so there is nothing to confirm.
    await pumpBanner(tester);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Your offline study is saved'), findsNothing);
  });

  testWidgets('swaps the spinner for a static icon under reduce motion',
      (tester) async {
    Outbox.pendingCount.value = 2;
    await pumpBanner(tester, reduceMotion: true);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.cloud_upload_rounded), findsOneWidget);
    // The count still carries the progress.
    expect(find.text('2 left'), findsOneWidget);
  });
}
