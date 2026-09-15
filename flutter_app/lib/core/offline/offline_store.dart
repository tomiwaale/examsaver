/// The on-device copy of everything a premium user can study without a network.
///
/// Records are kept as JSON strings in Hive boxes rather than as generated
/// TypeAdapters. That is deliberate: what we cache is the rows Supabase and the
/// API already hand us — `study_sets.items` is itself arbitrary JSON — so the
/// adapters would be pure ceremony, and a schema change on the server would
/// turn into a migration here instead of just flowing through.
///
/// Nothing in this file talks to the network. [OfflineSync] fills the boxes and
/// [Outbox] drains work back out of them; this is only the shelf.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

class OfflineStore {
  OfflineStore._();

  static const _setsBoxName = 'offline_study_sets';
  static const _reviewsBoxName = 'offline_card_reviews';
  static const _listsBoxName = 'offline_lists';
  static const _draftsBoxName = 'offline_quiz_drafts';
  static const _textsBoxName = 'offline_material_text';
  static const _metaBoxName = 'offline_meta';

  static const _kUserId = 'user_id';

  static late Box<String> _sets;
  static late Box<String> _reviews;
  static late Box<String> _lists;
  static late Box<String> _drafts;
  static late Box<String> _texts;
  static late Box<String> _meta;

  static bool _ready = false;

  /// True once the boxes are open. Every accessor below returns empty rather
  /// than throwing when this is false, so a failed init degrades to "no cache"
  /// instead of taking the app down.
  static bool get isReady => _ready;

  /// Whether writes are accepted at all.
  ///
  /// Set by [OfflineAccess] from the user's plan, and held here rather than
  /// read from there so the two files don't have to import each other. While it
  /// is false every `put` is a no-op, which is what keeps a Free or Standard
  /// user's device from quietly filling with a cache their plan never uses.
  static bool cachingEnabled = false;

  /// Heavy, premium-only caches: full decks, review state, drafts, extracted
  /// document text. These are what make the app genuinely usable with no
  /// connection, which is the thing the paywall sells.
  static bool get _canWrite => _ready && cachingEnabled;

  /// Light metadata caches: the list payloads behind the Materials tab, the
  /// subject chips, the saved-quizzes rail. Written for *everyone*, premium or
  /// not, because these are what a screen needs to paint something real on the
  /// first frame instead of a shimmer.
  ///
  /// This is a speed cache, not offline access. It only ever gives a reader a
  /// head start while a refresh runs behind it — [offlineFallback] still checks
  /// [OfflineAccess.enabled] before letting the cache *stand in* for a server
  /// that cannot be reached, so a free user with no network gets the same real
  /// error they get today.
  static bool get _canCacheMetadata => _ready;

  /// Open the boxes.
  ///
  /// [path] is for tests, which have no platform channels and so cannot use
  /// `initFlutter`'s path_provider lookup; production passes nothing.
  static Future<void> init({String? path}) async {
    if (_ready) return;
    try {
      if (path != null) {
        Hive.init(path);
      } else {
        await Hive.initFlutter();
      }
      // Six independent files, opened together rather than one after another.
      // Each open is a disk read plus a decode, and this runs before the first
      // frame — serialising them made cold start wait for the sum of six.
      final boxes = await Future.wait([
        Hive.openBox<String>(_setsBoxName),
        Hive.openBox<String>(_reviewsBoxName),
        Hive.openBox<String>(_listsBoxName),
        Hive.openBox<String>(_draftsBoxName),
        Hive.openBox<String>(_textsBoxName),
        Hive.openBox<String>(_metaBoxName),
      ]);
      _sets = boxes[0];
      _reviews = boxes[1];
      _lists = boxes[2];
      _drafts = boxes[3];
      _texts = boxes[4];
      _meta = boxes[5];
      _ready = true;
    } catch (e) {
      // A corrupt or unopenable box must not stop the app booting — the user
      // simply has no offline cache this run.
      debugPrint('[offline] store init failed: $e');
      _ready = false;
    }
  }

  // ── Ownership ──────────────────────────────────────────────────────────────

  /// Point the cache at [userId], wiping it first if it belonged to someone
  /// else.
  ///
  /// Shared devices are common in the markets this app serves, so the cache is
  /// scoped by wiping on change rather than by namespacing keys: a stale box
  /// can then never leak one student's material into another's library, even
  /// if a later read forgets to filter.
  static Future<void> bindUser(String? userId) async {
    if (!_ready) return;
    final previous = _meta.get(_kUserId);
    if (previous == userId) return;
    await clearContent();
    if (userId == null) {
      await _meta.delete(_kUserId);
    } else {
      await _meta.put(_kUserId, userId);
    }
  }

  /// The user this cache currently holds, if any.
  static String? get boundUserId => _ready ? _meta.get(_kUserId) : null;

  /// Drop every cached study row. Leaves the outbox alone — work queued while
  /// offline still belongs to the user who created it and must still be sent.
  static Future<void> clearContent() async {
    if (!_ready) return;
    await Future.wait([
      _sets.clear(),
      _reviews.clear(),
      _lists.clear(),
      _drafts.clear(),
      _texts.clear(),
    ]);
    // The size index lives in meta, which is not one of the boxes above —
    // leaving it behind would have Settings report documents that are gone.
    await _meta.delete(_kTextIndex);
  }

  // ── Study sets ─────────────────────────────────────────────────────────────

  /// Cache one `study_sets` row. Expects at least `id`; anything else the
  /// callers select is stored as-is.
  static Future<void> putStudySet(Map<String, dynamic> row) async {
    if (!_canWrite) return;
    final id = row['id'];
    if (id is! String || id.isEmpty) return;
    await _sets.put(id, jsonEncode({...row, _kCachedAt: _nowIso}));
  }

  static Future<void> putStudySets(Iterable<Map<String, dynamic>> rows) async {
    if (!_canWrite) return;
    final entries = <String, String>{};
    for (final row in rows) {
      final id = row['id'];
      if (id is! String || id.isEmpty) continue;
      entries[id] = jsonEncode({...row, _kCachedAt: _nowIso});
    }
    if (entries.isNotEmpty) await _sets.putAll(entries);
  }

  static Map<String, dynamic>? studySet(String id) => _decode(_sets.get(id));

  /// Every cached set, optionally narrowed to one `type` ('mcq', 'flashcard',
  /// 'fill_blank', 'summary').
  static List<Map<String, dynamic>> studySets({String? type}) {
    if (!_ready) return const [];
    final out = <Map<String, dynamic>>[];
    for (final raw in _sets.values) {
      final row = _decode(raw);
      if (row == null) continue;
      if (type != null && row['type'] != type) continue;
      out.add(row);
    }
    return out;
  }

  static Future<void> removeStudySet(String id) async {
    if (!_ready) return;
    await _sets.delete(id);
  }

  // ── Card reviews (SM-2 state) ──────────────────────────────────────────────

  /// `card_reviews` is unique on (user, study_set_id, card_id); the first two
  /// of those are the key here, since the box is already scoped to one user.
  static String _reviewKey(String setId, String cardId) => '$setId::$cardId';

  static Future<void> putCardReview(Map<String, dynamic> row) async {
    if (!_canWrite) return;
    final setId = row['study_set_id'];
    final cardId = row['card_id'];
    if (setId is! String || cardId is! String) return;
    await _reviews.put(_reviewKey(setId, cardId), jsonEncode(row));
  }

  static Future<void> putCardReviews(Iterable<Map<String, dynamic>> rows) async {
    if (!_canWrite) return;
    final entries = <String, String>{};
    for (final row in rows) {
      final setId = row['study_set_id'];
      final cardId = row['card_id'];
      if (setId is! String || cardId is! String) continue;
      entries[_reviewKey(setId, cardId)] = jsonEncode(row);
    }
    if (entries.isNotEmpty) await _reviews.putAll(entries);
  }

  static Map<String, dynamic>? cardReview(String setId, String cardId) =>
      _ready ? _decode(_reviews.get(_reviewKey(setId, cardId))) : null;

  static List<Map<String, dynamic>> allCardReviews() {
    if (!_ready) return const [];
    final out = <Map<String, dynamic>>[];
    for (final raw in _reviews.values) {
      final row = _decode(raw);
      if (row != null) out.add(row);
    }
    return out;
  }

  static List<Map<String, dynamic>> cardReviewsForSet(String setId) => [
        for (final row in allCardReviews())
          if (row['study_set_id'] == setId) row,
      ];

  // ── Quiz drafts ────────────────────────────────────────────────────────────
  //
  // A paused quiz lives in `quiz_attempt_drafts` server-side, which means a run
  // paused with no connection had nowhere to checkpoint and lost its place. The
  // local copy is written first and is authoritative while offline; the two are
  // reconciled by `updated_at` when a connection returns.

  static Future<void> putDraft(String setId, Map<String, dynamic> row) async {
    if (!_canWrite) return;
    await _drafts.put(setId, jsonEncode(row));
  }

  static Map<String, dynamic>? draft(String setId) =>
      _ready ? _decode(_drafts.get(setId)) : null;

  static Future<void> removeDraft(String setId) async {
    if (!_ready) return;
    await _drafts.delete(setId);
  }

  // ── Cached list responses ──────────────────────────────────────────────────
  //
  // Whole payloads that have no natural per-row key — the saved-quizzes RPC
  // result, for instance — stored under a caller-chosen name.

  static Future<void> putList(String name, List<dynamic> rows) async {
    if (!_canCacheMetadata) return;
    await _lists.put(name, jsonEncode(rows));
  }

  static List<Map<String, dynamic>>? list(String name) {
    if (!_ready) return null;
    final raw = _lists.get(name);
    if (raw == null) return null;
    try {
      return [
        for (final row in jsonDecode(raw) as List)
          Map<String, dynamic>.from(row as Map),
      ];
    } catch (_) {
      return null;
    }
  }

  // ── Pinned sets ────────────────────────────────────────────────────────────
  //
  // Automatic caching keeps what is recent and what the schedule points at,
  // which covers most of what a student reaches for. Pinning is for the set
  // that is neither — the exam paper from two months ago they want on the plane
  // tomorrow — and it is a promise to keep, not a copy instruction: a pinned
  // set is always included in the sync, however old it gets.

  static const _kPinnedSets = 'pinned_sets';
  static const _kPinnedMaterials = 'pinned_materials';

  static Set<String> get pinnedSetIds => _pinned(_kPinnedSets);

  static bool isPinned(String setId) => pinnedSetIds.contains(setId);

  static Future<void> setPinned(String setId, bool pinned) =>
      _setPinned(_kPinnedSets, setId, pinned);

  /// Materials pinned for offline reading. Separate from sets: keeping the
  /// questions from a document and keeping the document itself are different
  /// requests, and the second one is far more expensive.
  static Set<String> get pinnedMaterialIds => _pinned(_kPinnedMaterials);

  static bool isMaterialPinned(String materialId) =>
      pinnedMaterialIds.contains(materialId);

  static Future<void> setMaterialPinned(String materialId, bool pinned) =>
      _setPinned(_kPinnedMaterials, materialId, pinned);

  static Set<String> _pinned(String key) {
    final raw = meta(key);
    if (raw == null) return const {};
    try {
      return {
        for (final id in jsonDecode(raw) as List)
          if (id is String) id,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Forget every pin.
  ///
  /// Deliberately not part of [clearContent]. That runs on a downgrade, where
  /// the content is no longer the user's to keep but their intent still is — so
  /// re-subscribing restores what they had chosen. This is the other case: the
  /// user asking, in Settings, for it all to be gone. Without it the next sync
  /// would cheerfully download everything they just cleared.
  static Future<void> clearPins() async {
    if (!_ready) return;
    await _meta.delete(_kPinnedSets);
    await _meta.delete(_kPinnedMaterials);
  }

  static Future<void> _setPinned(String key, String id, bool pinned) async {
    if (!_ready) return;
    final ids = _pinned(key).toSet();
    if (pinned) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    await putMeta(key, jsonEncode(ids.toList()));
  }

  // ── Extracted document text ────────────────────────────────────────────────
  //
  // The heaviest thing the cache holds, and the only one that needs a budget:
  // a set of questions is a few kilobytes, while the text behind a hundred-page
  // PDF is a few hundred. Keeping every document a heavy user has ever uploaded
  // would run to tens of megabytes of material they will never reopen.
  //
  // So text is kept on a fixed budget and evicted least-recently-read first,
  // with one exception: a material the user pinned is never evicted. Pinning is
  // an explicit instruction, and silently dropping what someone asked to keep
  // is worse than going slightly over.

  /// Ceiling for cached document text. Roughly fifty hundred-page PDFs, which
  /// is far more than anyone revises from at once.
  static const defaultMaterialTextBudgetBytes = 15 * 1024 * 1024;

  /// Largest single document kept. A textbook-sized extraction would evict
  /// everything else on its own, so it is refused instead.
  static const defaultMaxMaterialTextBytes = 3 * 1024 * 1024;

  /// The live limits. Variables rather than constants only so tests can shrink
  /// them — filling a real 15MB budget in a unit test would cost more time than
  /// the behaviour it proves. Production never reassigns these.
  static int materialTextBudgetBytes = defaultMaterialTextBudgetBytes;
  static int maxMaterialTextBytes = defaultMaxMaterialTextBytes;

  /// Size and last-read time per cached document, kept apart from the text
  /// itself under this meta key.
  ///
  /// The separation is the point. Eviction and the Settings readout both need
  /// every document's size, and if that lived alongside the text then totalling
  /// it would mean parsing the entire cache — megabytes of JSON on every write
  /// and on every rebuild of the Settings screen. The index is a few hundred
  /// bytes; the payloads are only ever touched one at a time, by id.
  static const _kTextIndex = 'material_text_index';

  static Map<String, ({int bytes, DateTime readAt})> get _textIndex {
    final raw = meta(_kTextIndex);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map;
      return {
        for (final entry in decoded.entries)
          entry.key as String: (
            bytes: ((entry.value as Map)['b'] as num?)?.toInt() ?? 0,
            readAt: DateTime.tryParse((entry.value as Map)['r'] as String? ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0),
          ),
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _writeTextIndex(
      Map<String, ({int bytes, DateTime readAt})> index) async {
    await putMeta(
      _kTextIndex,
      jsonEncode({
        for (final entry in index.entries)
          entry.key: {
            'b': entry.value.bytes,
            'r': entry.value.readAt.toUtc().toIso8601String(),
          },
      }),
    );
  }

  /// Cache [text] for [materialId]. Returns false when it was refused for
  /// being too large, so the caller can say so rather than claim success.
  static Future<bool> putMaterialText(String materialId, String text) async {
    if (!_canWrite) return false;
    if (text.length > maxMaterialTextBytes) return false;

    await _texts.put(materialId, text);
    final index = _textIndex
      ..[materialId] = (bytes: text.length, readAt: DateTime.now().toUtc());
    await _writeTextIndex(index);

    await _evictMaterialText();
    return true;
  }

  static String? materialText(String materialId) {
    if (!_ready) return null;
    final text = _texts.get(materialId);
    if (text == null) return null;

    // Reading is what keeps a document alive in the cache — record it so the
    // eviction order reflects what the user actually comes back to.
    final index = _textIndex;
    final existing = index[materialId];
    index[materialId] =
        (bytes: existing?.bytes ?? text.length, readAt: DateTime.now().toUtc());
    unawaited(_writeTextIndex(index));

    return text;
  }

  static bool hasMaterialText(String materialId) =>
      _ready && _texts.containsKey(materialId);

  /// Total bytes of document text held, for the Settings readout.
  static int get materialTextBytes {
    if (!_ready) return 0;
    var total = 0;
    for (final entry in _textIndex.values) {
      total += entry.bytes;
    }
    return total;
  }

  static Future<void> removeMaterialText(String materialId) async {
    if (!_ready) return;
    await _texts.delete(materialId);
    await _writeTextIndex(_textIndex..remove(materialId));
  }

  /// Drop least-recently-read documents until the cache is back inside its
  /// budget. Pinned materials are skipped.
  static Future<void> _evictMaterialText() async {
    if (!_ready) return;

    final index = _textIndex;
    var total = 0;
    for (final entry in index.values) {
      total += entry.bytes;
    }
    if (total <= materialTextBudgetBytes) return;

    final coldestFirst = index.entries.toList()
      ..sort((a, b) => a.value.readAt.compareTo(b.value.readAt));

    for (final entry in coldestFirst) {
      if (total <= materialTextBudgetBytes) break;
      if (isMaterialPinned(entry.key)) continue;
      await _texts.delete(entry.key);
      index.remove(entry.key);
      total -= entry.value.bytes;
    }
    await _writeTextIndex(index);
  }

  // ── Freshness ──────────────────────────────────────────────────────────────

  static const _kCachedAt = '_cached_at';

  /// When [row] was written, for any caller that wants to age a cache out.
  static DateTime? cachedAt(Map<String, dynamic> row) {
    final raw = row[_kCachedAt];
    return raw is String ? DateTime.tryParse(raw) : null;
  }

  static Future<void> putMeta(String key, String value) async {
    if (!_ready) return;
    await _meta.put(key, value);
  }

  static String? meta(String key) => _ready ? _meta.get(key) : null;

  static String get _nowIso => DateTime.now().toUtc().toIso8601String();

  /// Return the store to its pre-init state. Tests only.
  @visibleForTesting
  static void resetForTesting() {
    _ready = false;
    cachingEnabled = false;
    materialTextBudgetBytes = defaultMaterialTextBudgetBytes;
    maxMaterialTextBytes = defaultMaxMaterialTextBytes;
  }

  static Map<String, dynamic>? _decode(String? raw) {
    if (raw == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return null;
    }
  }

  /// Rough size of the cache, for a Settings readout. Counts rows, not bytes —
  /// bytes would mean walking every value on every build.
  static ({int sets, int reviews, int documents, int textBytes}) get counts =>
      _ready
          ? (
              sets: _sets.length,
              reviews: _reviews.length,
              documents: _textIndex.length,
              textBytes: materialTextBytes,
            )
          : (sets: 0, reviews: 0, documents: 0, textBytes: 0);
}
