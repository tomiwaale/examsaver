/// Work the user has done locally, waiting its turn to reach the server.
///
/// Every offline mutation lands here as a durable row and is replayed in the
/// order it was created once a connection returns. Three rules shape it:
///
///  * **Order is preserved, strictly.** Two reviews of the same card compose —
///    rating it "again" and then "good" is a different schedule from the
///    reverse — so a failed entry stops the drain rather than letting the ones
///    behind it overtake it.
///  * **Replay is idempotent.** Each entry carries a `client_mutation_id` that
///    the backend records and refuses twice. Without it a response lost on a
///    flaky connection would be retried and the user would be credited the XP,
///    the streak and the review event a second time.
///  * **A poison entry is dropped, not retried forever.** Something the server
///    rejects outright (a deleted study set, a malformed payload) would
///    otherwise block every later review behind it permanently.
///
/// The queue knows nothing about what it is sending: features register a
/// [OutboxSender] for their own kind, which keeps `core/` free of feature
/// imports.
library;

import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

/// What a sender reports back to the queue.
enum OutboxResult {
  /// Applied — drop the entry.
  done,

  /// Could not reach the server. Keep the entry and stop draining; the next
  /// attempt starts here.
  retry,

  /// The server understood and refused. Retrying will never help, so drop it.
  discard,
}

typedef OutboxSender = Future<OutboxResult> Function(
    Map<String, dynamic> payload);

/// One queued mutation.
class OutboxEntry {
  final String id;
  final String kind;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final int attempts;

  const OutboxEntry({
    required this.id,
    required this.kind,
    required this.payload,
    required this.createdAt,
    this.attempts = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'payload': payload,
        'created_at': createdAt.toIso8601String(),
        'attempts': attempts,
      };

  static OutboxEntry? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    final kind = j['kind'];
    if (id is! String || kind is! String) return null;
    return OutboxEntry(
      id: id,
      kind: kind,
      payload: Map<String, dynamic>.from((j['payload'] as Map?) ?? const {}),
      createdAt: DateTime.tryParse(j['created_at'] as String? ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      attempts: (j['attempts'] as num?)?.toInt() ?? 0,
    );
  }

  OutboxEntry withAttempt() => OutboxEntry(
        id: id,
        kind: kind,
        payload: payload,
        createdAt: createdAt,
        attempts: attempts + 1,
      );
}

class Outbox {
  Outbox._();

  static const _boxName = 'offline_outbox';

  /// Give up on an entry after this many failed sends. Sized so a few days of
  /// intermittent connectivity never loses work, while a genuinely stuck entry
  /// still clears out instead of blocking the queue for good.
  static const maxAttempts = 12;

  static const _uuid = Uuid();

  static Box<String>? _box;
  static final Map<String, OutboxSender> _senders = {};

  /// Bumped whenever the queue changes, so the UI can show a pending count
  /// without polling the box.
  static final ValueNotifier<int> pendingCount = ValueNotifier(0);

  static Completer<void>? _drainCompleter;
  static bool get isReady => _box != null;

  /// Open the queue. [path] is for tests — see [OfflineStore.init].
  static Future<void> init({String? path}) async {
    if (_box != null) return;
    try {
      if (path != null) {
        Hive.init(path);
      } else {
        await Hive.initFlutter();
      }
      _box = await Hive.openBox<String>(_boxName);
      _refreshCount();
    } catch (e) {
      debugPrint('[outbox] init failed: $e');
    }
  }

  /// Claim [kind] for [sender]. Call once, at startup.
  static void register(String kind, OutboxSender sender) {
    _senders[kind] = sender;
  }

  /// Queue a mutation and return the `client_mutation_id` stamped on it.
  ///
  /// Pass [id] when the caller already tried to send this mutation and the
  /// attempt failed inconclusively — reusing that id is what lets the backend
  /// recognise the replay as the same write, rather than applying it twice.
  static Future<String> enqueue(
    String kind,
    Map<String, dynamic> payload, {
    String? id,
  }) async {
    id ??= _uuid.v4();
    final entry = OutboxEntry(
      id: id,
      kind: kind,
      payload: {...payload, 'client_mutation_id': id},
      createdAt: DateTime.now().toUtc(),
    );
    final box = _box;
    if (box == null) {
      debugPrint('[outbox] dropped $kind — queue unavailable');
      return id;
    }
    await box.put(id, jsonEncode(entry.toJson()));
    _refreshCount();
    return id;
  }

  /// Entries in the order they must be sent.
  static List<OutboxEntry> get pending {
    final box = _box;
    if (box == null) return const [];
    final entries = <OutboxEntry>[];
    for (final raw in box.values) {
      try {
        final entry = OutboxEntry.fromJson(
            Map<String, dynamic>.from(jsonDecode(raw) as Map));
        if (entry != null) entries.add(entry);
      } catch (_) {
        // Unreadable row — it will be swept below.
      }
    }
    entries.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return entries;
  }

  /// How many entries of [kind] are waiting.
  static int countOf(String kind) =>
      pending.where((e) => e.kind == kind).length;

  /// Send everything waiting, oldest first.
  ///
  /// Safe to call at any time and from anywhere — concurrent calls collapse
  /// into the one already running, so a connectivity change arriving mid-drain
  /// cannot start a second pass and send an entry twice.
  static Future<void> drain() {
    final box = _box;
    if (box == null) return Future.value();
    final active = _drainCompleter;
    if (active != null) return active.future;

    final completion = Completer<void>();
    _drainCompleter = completion;
    unawaited(_drainQueue(box, completion));
    return completion.future;
  }

  static Future<void> _drainQueue(
      Box<String> box, Completer<void> completion) async {
    try {
      // Re-read after each send: a fast learner can queue more card ratings
      // while the first request is in flight. A one-time snapshot left those
      // later ratings waiting until the next app launch or reconnect.
      final skipped = <String>{};
      while (true) {
        final candidates =
            pending.where((entry) => !skipped.contains(entry.id)).toList();
        if (candidates.isEmpty) break;
        final entry = candidates.first;
        final sender = _senders[entry.kind];
        if (sender == null) {
          // Nothing claims this kind — most likely a queue written by a newer
          // build. Leave it; a later version will know what to do with it.
          skipped.add(entry.id);
          continue;
        }

        OutboxResult result;
        try {
          result = await sender(entry.payload);
        } catch (e) {
          debugPrint('[outbox] ${entry.kind} threw: $e');
          result = OutboxResult.retry;
        }

        switch (result) {
          case OutboxResult.done:
          case OutboxResult.discard:
            await box.delete(entry.id);
          case OutboxResult.retry:
            final next = entry.withAttempt();
            if (next.attempts >= maxAttempts) {
              debugPrint(
                  '[outbox] giving up on ${entry.kind} after ${next.attempts}');
              await box.delete(entry.id);
              continue;
            }
            await box.put(entry.id, jsonEncode(next.toJson()));
            // Order matters more than throughput: stop here so the entries
            // behind this one keep their place in line.
            _refreshCount();
            return;
        }
      }
    } catch (error, stackTrace) {
      if (!completion.isCompleted) {
        completion.completeError(error, stackTrace);
      }
    } finally {
      _refreshCount();
      if (identical(_drainCompleter, completion)) _drainCompleter = null;
      if (!completion.isCompleted) completion.complete();
    }
  }

  /// Forget everything queued. Used when the cache is handed to a different
  /// user — work belonging to the previous session must not be sent under the
  /// new one's credentials.
  static Future<void> clear() async {
    await _box?.clear();
    _refreshCount();
  }

  static void _refreshCount() {
    pendingCount.value = _box?.length ?? 0;
  }

  /// Return the queue to its pre-init state. Tests only — production opens the
  /// box once at startup and holds it for the life of the process.
  @visibleForTesting
  static void resetForTesting() {
    _senders.clear();
    _box = null;
    _drainCompleter = null;
    pendingCount.value = 0;
  }
}
