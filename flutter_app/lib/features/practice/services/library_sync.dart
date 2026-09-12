/// Pulls a premium user's study library onto the device so it can be practised
/// with no network.
///
/// Runs opportunistically rather than on a schedule: after sign-in, when the
/// connection comes back, and whenever the Practice tab is opened while online.
/// The user never asks for it and never waits on it — a sync that fails is a
/// no-op, and the worst case is that the cache is a little older than it could
/// have been.
///
/// What it keeps is bounded on purpose. `study_sets.items` holds every question
/// of every quiz, so caching a heavy user's whole history would be tens of
/// megabytes for material they will never reopen. The budget goes to the two
/// things offline study actually needs: everything the spaced-repetition
/// schedule points at, and the most recent sets.
library;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/offline/connectivity.dart';
import '../../../core/offline/offline_access.dart';
import '../../../core/offline/offline_store.dart';

/// Cache key for the saved-quizzes list.
const kSavedQuizzesList = 'saved_quizzes';

/// Cache key for the materials list. Holds every material's metadata but not
/// its extracted text, which is budgeted separately — see [OfflineStore].
const kMaterialsList = 'materials';

/// Cache key for the user's subjects, which the materials screen groups by.
const kSubjectsList = 'subjects';

/// How many recent sets to keep beyond the ones the schedule needs.
const _recentSetBudget = 60;

/// Don't re-sync more often than this; the Practice tab can be opened
/// repeatedly and each pass is several round trips.
const _minInterval = Duration(minutes: 10);

const _kLastSyncedAt = 'library_synced_at';

/// What happened when a material was pinned for offline reading.
enum PinResult {
  /// The text is on the device now.
  ready,

  /// Pinned, but there was no connection to fetch it with — the next sync
  /// will pick it up.
  queued,

  /// This document has no extracted text to keep (a failed or pending
  /// extraction, or a topic with no source behind it).
  nothingToKeep,

  /// Bigger than [OfflineStore.maxMaterialTextBytes]. Keeping it would evict
  /// everything else, so it is refused rather than allowed to crowd the cache.
  tooLarge,
}

class LibrarySync {
  LibrarySync._();

  static bool _running = false;

  /// Refresh the offline copy of the library.
  ///
  /// [force] skips the [_minInterval] throttle — used when the user explicitly
  /// pulls to refresh, or right after reconnecting.
  static Future<void> run({bool force = false}) async {
    if (!OfflineAccess.enabled || !OfflineStore.isReady) return;
    if (!ConnectivityService.isOnline.value) return;
    if (_running) return;

    if (!force && _isFresh) return;

    final sb = Supabase.instance.client;
    final userId = sb.auth.currentUser?.id;
    if (userId == null) return;

    _running = true;
    try {
      // 1. SM-2 state. Small rows, and the thing the due-review deck is built
      //    from, so it is always fetched whole.
      final reviewRows = await sb
          .from('card_reviews')
          .select(
              'study_set_id, card_id, card_index, ease_factor, interval_days, repetitions, next_review_at, reviewed_at')
          .eq('user_id', userId);

      final reviews = [
        for (final r in reviewRows as List) Map<String, dynamic>.from(r as Map),
      ];
      await OfflineStore.putCardReviews(reviews);

      // 2. The sets those reviews point at — without these the schedule is a
      //    list of card ids with no cards behind it.
      final scheduledSetIds = <String>{
        for (final r in reviews)
          if (r['study_set_id'] is String) r['study_set_id'] as String,
      };

      // 3. Anything the user pinned, which by definition may be older than the
      //    recent window below and must survive it.
      final keepSetIds = {...scheduledSetIds, ...OfflineStore.pinnedSetIds};

      // 4. The most recent sets, whatever their type, so "open the quiz I made
      //    yesterday" works on the bus.
      final recentRows = await sb
          .from('study_sets')
          .select(
              'id, material_id, type, title, difficulty, usmle_mode, items, created_at')
          .eq('is_archived', false)
          .order('created_at', ascending: false)
          .limit(_recentSetBudget);

      final sets = <String, Map<String, dynamic>>{
        for (final r in recentRows as List)
          (r as Map)['id'] as String: Map<String, dynamic>.from(r),
      };

      // Anything pinned or scheduled that the recent window missed.
      final missing = keepSetIds.where((id) => !sets.containsKey(id)).toList();
      if (missing.isNotEmpty) {
        final extraRows = await sb
            .from('study_sets')
            .select(
                'id, material_id, type, title, difficulty, usmle_mode, items, created_at')
            .inFilter('id', missing)
            .eq('is_archived', false);
        for (final r in extraRows as List) {
          final row = Map<String, dynamic>.from(r as Map);
          sets[row['id'] as String] = row;
        }
      }

      await OfflineStore.putStudySets(sets.values);

      // 5. The saved-quizzes list, so the library screen has something to show
      //    before anything is opened.
      try {
        final quizRows = await sb.rpc('get_saved_quizzes', params: {
          'p_user_id': userId,
          'p_material_id': null,
        });
        await OfflineStore.putList(kSavedQuizzesList, quizRows as List);
      } catch (e) {
        // The list is a convenience; the sets themselves are the substance.
        debugPrint('[sync] saved quizzes list skipped: $e');
      }

      // 6. Materials and subjects — metadata only, so the library renders
      //    offline even if the user never opened the tab while connected.
      try {
        final materialRows = await sb
            .from('materials')
            .select(
                'id, title, file_name, status, error_message, created_at, exam_date, subject_id, source')
            .eq('user_id', userId)
            .order('created_at', ascending: false);
        await OfflineStore.putList(kMaterialsList, materialRows as List);

        final subjectRows = await sb
            .from('subjects')
            .select('id, name, color_hex, created_at')
            .eq('user_id', userId)
            .order('created_at', ascending: true);
        await OfflineStore.putList(kSubjectsList, subjectRows as List);
      } catch (e) {
        debugPrint('[sync] materials skipped: $e');
      }

      // 7. The extracted text of pinned documents. Deliberately last and
      //    deliberately narrow: this is the only payload measured in megabytes,
      //    so it is fetched for documents the user explicitly asked to keep and
      //    for nothing else. Everything they merely opened is already cached by
      //    the detail screen on its way past.
      await _downloadPinnedDocuments(sb);

      await OfflineStore.putMeta(
          _kLastSyncedAt, DateTime.now().toUtc().toIso8601String());
      debugPrint(
          '[sync] cached ${sets.length} sets, ${reviews.length} reviews');
    } catch (e) {
      debugPrint('[sync] failed: $e');
    } finally {
      _running = false;
    }
  }

  /// Fetch text for any pinned material we do not already hold.
  static Future<void> _downloadPinnedDocuments(SupabaseClient sb) async {
    final wanted = [
      for (final id in OfflineStore.pinnedMaterialIds)
        if (!OfflineStore.hasMaterialText(id)) id,
    ];
    if (wanted.isEmpty) return;

    for (final id in wanted) {
      try {
        final row = await sb
            .from('materials')
            .select('raw_text')
            .eq('id', id)
            .maybeSingle();
        final text = row?['raw_text'];
        if (text is String && text.isNotEmpty) {
          await OfflineStore.putMaterialText(id, text);
        }
      } catch (e) {
        // One unreachable document must not abandon the rest.
        debugPrint('[sync] pinned document $id skipped: $e');
      }
    }
  }

  /// Keep this material's text on the device for offline reading.
  ///
  /// Returns [PinResult] rather than a bool because there are three outcomes
  /// worth telling the user apart: it is on the device now, it will be when
  /// they reconnect, or it is too large to keep at all.
  static Future<PinResult> pinMaterial(String materialId) async {
    await OfflineStore.setMaterialPinned(materialId, true);

    if (OfflineStore.hasMaterialText(materialId)) return PinResult.ready;
    if (!ConnectivityService.isOnline.value) return PinResult.queued;

    try {
      final row = await Supabase.instance.client
          .from('materials')
          .select('raw_text')
          .eq('id', materialId)
          .maybeSingle();
      final text = row?['raw_text'];
      if (text is! String || text.isEmpty) return PinResult.nothingToKeep;

      final stored = await OfflineStore.putMaterialText(materialId, text);
      return stored ? PinResult.ready : PinResult.tooLarge;
    } catch (e) {
      debugPrint('[sync] pin material fetch failed: $e');
      return PinResult.queued;
    }
  }

  /// Stop keeping this material offline, and drop the text.
  ///
  /// Unlike unpinning a quiz — where the copy is small and may be mid-use —
  /// document text is the expensive thing the budget exists for, so withdrawing
  /// the pin reclaims the space immediately. That is what the user is asking
  /// for when they turn it off.
  static Future<void> unpinMaterial(String materialId) async {
    await OfflineStore.setMaterialPinned(materialId, false);
    await OfflineStore.removeMaterialText(materialId);
  }

  static bool get _isFresh {
    final raw = OfflineStore.meta(_kLastSyncedAt);
    if (raw == null) return false;
    final at = DateTime.tryParse(raw);
    if (at == null) return false;
    return DateTime.now().toUtc().difference(at) < _minInterval;
  }

  /// Promise to keep [setId] on the device, and fetch it now if we can.
  ///
  /// Returns true when the set is actually available offline afterwards. The
  /// flag is set either way — a pin made with no connection is honoured by the
  /// next sync — but the caller needs to know which of the two things to tell
  /// the user.
  static Future<bool> pin(String setId) async {
    await OfflineStore.setPinned(setId, true);

    if (OfflineStore.studySet(setId) != null) return true;
    if (!ConnectivityService.isOnline.value) return false;

    try {
      final sb = Supabase.instance.client;
      final row = await sb
          .from('study_sets')
          .select(
              'id, material_id, type, title, difficulty, usmle_mode, items, created_at')
          .eq('id', setId)
          .maybeSingle();
      if (row == null) return false;
      await OfflineStore.putStudySet(Map<String, dynamic>.from(row));
      return OfflineStore.studySet(setId) != null;
    } catch (e) {
      debugPrint('[sync] pin fetch failed: $e');
      return false;
    }
  }

  /// Stop guaranteeing [setId] stays on the device.
  ///
  /// The cached copy is deliberately left alone. Unpinning withdraws a promise;
  /// it is not a request to delete something the user may be halfway through,
  /// and a set that is recent or still scheduled is legitimately cached on its
  /// own merits anyway.
  static Future<void> unpin(String setId) =>
      OfflineStore.setPinned(setId, false);

  /// When the library was last copied down, for a Settings readout.
  static DateTime? get lastSyncedAt {
    final raw = OfflineStore.meta(_kLastSyncedAt);
    return raw == null ? null : DateTime.tryParse(raw)?.toLocal();
  }
}
