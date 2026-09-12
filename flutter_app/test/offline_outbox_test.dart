import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:examsaver/core/offline/outbox.dart';

/// The outbox is the part of offline study that can silently corrupt a user's
/// record — by losing work, by replaying it twice, or by letting one stuck
/// entry bury everything behind it. These cases pin the three rules that stop
/// that happening.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('outbox_test');
    Hive.init(dir.path);
    await Outbox.init(path: dir.path);
    await Outbox.clear();
  });

  tearDown(() async {
    await Hive.close();
    Outbox.resetForTesting();
    await dir.delete(recursive: true);
  });

  test('replays entries oldest first', () async {
    final sent = <String>[];
    Outbox.register('note', (payload) async {
      sent.add(payload['text'] as String);
      return OutboxResult.done;
    });

    await Outbox.enqueue('note', {'text': 'first'});
    await Outbox.enqueue('note', {'text': 'second'});
    await Outbox.enqueue('note', {'text': 'third'});

    await Outbox.drain();

    expect(sent, ['first', 'second', 'third']);
    expect(Outbox.pending, isEmpty);
  });

  test('a failed entry holds the queue rather than being overtaken', () async {
    // Two reviews of the same card compose — "again" then "good" is a
    // different schedule from the reverse — so the one behind a failure must
    // not be allowed past it.
    final sent = <String>[];
    var failFirst = true;
    Outbox.register('note', (payload) async {
      if (payload['text'] == 'first' && failFirst) return OutboxResult.retry;
      sent.add(payload['text'] as String);
      return OutboxResult.done;
    });

    await Outbox.enqueue('note', {'text': 'first'});
    await Outbox.enqueue('note', {'text': 'second'});

    await Outbox.drain();
    expect(sent, isEmpty, reason: 'second must not jump the stalled first');
    expect(Outbox.pending, hasLength(2));
    expect(Outbox.pending.first.attempts, 1);

    failFirst = false;
    await Outbox.drain();
    expect(sent, ['first', 'second']);
  });

  test('an entry the server refuses is dropped, not retried forever', () async {
    Outbox.register('note', (_) async => OutboxResult.discard);

    await Outbox.enqueue('note', {'text': 'deleted set'});
    await Outbox.drain();

    expect(Outbox.pending, isEmpty);
  });

  test('gives up on an entry that never sends', () async {
    Outbox.register('note', (_) async => OutboxResult.retry);
    await Outbox.enqueue('note', {'text': 'doomed'});

    for (var i = 0; i < Outbox.maxAttempts; i++) {
      await Outbox.drain();
    }

    expect(Outbox.pending, isEmpty,
        reason: 'a poison entry must eventually clear the queue');
  });

  test('stamps a client_mutation_id and keeps it across retries', () async {
    final seen = <String>[];
    var fail = true;
    Outbox.register('note', (payload) async {
      seen.add(payload['client_mutation_id'] as String);
      if (fail) {
        fail = false;
        return OutboxResult.retry;
      }
      return OutboxResult.done;
    });

    await Outbox.enqueue('note', {'text': 'once'});
    await Outbox.drain();
    await Outbox.drain();

    // Same id both times: this is what lets the backend recognise the second
    // send as the same write and refuse to apply it twice.
    expect(seen, hasLength(2));
    expect(seen.first, seen.last);
  });

  test('honours a caller-supplied id so a lost response can be retried safely',
      () async {
    String? received;
    Outbox.register('note', (payload) async {
      received = payload['client_mutation_id'] as String?;
      return OutboxResult.done;
    });

    // The live attempt used this id and failed inconclusively; the queue must
    // reuse it rather than minting a new one.
    await Outbox.enqueue('note', {'text': 'x'}, id: 'known-id');
    await Outbox.drain();

    expect(received, 'known-id');
  });

  test('a sender that throws is treated as retryable, not lost', () async {
    Outbox.register('note', (_) async => throw const SocketException('down'));
    await Outbox.enqueue('note', {'text': 'keep me'});

    await Outbox.drain();

    expect(Outbox.pending, hasLength(1));
  });

  test('leaves entries whose kind nothing claims', () async {
    // A queue written by a newer build. Dropping these would lose real work.
    await Outbox.enqueue('from_the_future', {'text': 'x'});
    await Outbox.drain();

    expect(Outbox.pending, hasLength(1));
  });
}
