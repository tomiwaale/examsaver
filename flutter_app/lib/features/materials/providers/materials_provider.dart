import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/offline/offline_read.dart';
import '../../../core/offline/offline_store.dart';
import '../../auth/providers/auth_provider.dart';
import '../../practice/services/library_sync.dart';
import '../models/material_model.dart';

/// How often to re-read the list while a material is still being processed.
const _processingPollInterval = Duration(seconds: 5);

/// Polling stops after this long. Processing that has not resolved by now is
/// stuck server-side, and a list nobody is looking at should not keep waking
/// the radio for the rest of the session.
const _processingPollWindow = Duration(minutes: 20);

class MaterialsNotifier extends AsyncNotifier<List<MaterialModel>> {
  Timer? _pollTimer;
  DateTime? _pollDeadline;
  bool _disposed = false;

  @override
  Future<List<MaterialModel>> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _stopPolling();
    });

    final user = ref.watch(currentUserProvider);
    if (user == null) {
      _stopPolling();
      return [];
    }

    // A fresh build is a fresh reason to wait — extend the window rather than
    // inheriting a deadline from an earlier upload.
    _pollDeadline = DateTime.now().add(_processingPollWindow);

    final read = _read(user.id);
    final cached = read.cached;

    // Nothing stored yet (first run, or a user who has never been online on
    // this device) — behave exactly as before and wait for the server.
    if (cached == null) {
      final materials = await read.fresh;
      _schedulePoll(materials);
      return materials;
    }

    // Something real to draw. Hand it back for the first frame and let the
    // refresh land on its own; the list is metadata only, so a few seconds of
    // staleness is invisible next to a shimmer the user has to sit through.
    _schedulePoll(cached);
    unawaited(read.fresh.then((materials) {
      if (_disposed) return;
      state = AsyncData(materials);
      _schedulePoll(materials);
    }, onError: (Object _) {
      // The user is looking at their real library. A failed background refresh
      // is not worth replacing it with an error.
    }));

    return cached;
  }

  /// The cached list plus the refresh, without awaiting either.
  ({List<MaterialModel>? cached, Future<List<MaterialModel>> fresh}) _read(
    String userId,
  ) {
    return cacheFirst(
      online: () async {
        final response = await Supabase.instance.client
            .from('materials')
            .select('id, title, file_name, status, error_message, created_at, exam_date, subject_id, source')
            .eq('user_id', userId)
            .order('created_at', ascending: false);

        // Metadata only — cheap to keep, and it is what makes the Materials tab
        // render at all without a connection. The extracted text behind each
        // row is far larger and is cached on its own budget.
        await OfflineStore.putList(kMaterialsList, response as List);

        return [
          for (final row in response as List)
            MaterialModel.fromJson(Map<String, dynamic>.from(row as Map)),
        ];
      },
      cached: () {
        final rows = OfflineStore.list(kMaterialsList);
        if (rows == null) return null;
        return [for (final row in rows) MaterialModel.fromJson(row)];
      },
    );
  }

  Future<List<MaterialModel>> _fetch(String userId) =>
      _read(userId).fresh;

  /// Documents are processed by a background task on the server, so a material
  /// can turn ready minutes after the upload screen was closed. Without this
  /// the list would sit on a stale "Extracting text…" until the user thought
  /// to pull-to-refresh — which is exactly the moment we tell them they are
  /// free to walk away.
  void _schedulePoll(List<MaterialModel> materials) {
    _pollTimer?.cancel();
    _pollTimer = null;

    if (!materials.any((m) => m.isProcessing)) return;
    final deadline = _pollDeadline;
    if (deadline != null && DateTime.now().isAfter(deadline)) return;

    _pollTimer = Timer(_processingPollInterval, _poll);
  }

  Future<void> _poll() async {
    final user = ref.read(currentUserProvider);
    if (user == null) return;

    try {
      final materials = await _fetch(user.id);
      // Assign straight to data: a poll must never flash the list back to a
      // loading skeleton under someone who is reading it.
      state = AsyncValue.data(materials);
      _schedulePoll(materials);
    } catch (_) {
      // Transient network failure — keep what is on screen and try again.
      _schedulePoll(state.valueOrNull ?? const []);
    }
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(build);
  }

  Future<void> setExamDate(String materialId, DateTime date) async {
    await Supabase.instance.client
        .from('materials')
        .update({'exam_date': date.toUtc().toIso8601String()})
        .eq('id', materialId);

    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncValue.data([
        for (final m in current)
          if (m.id == materialId) m.copyWith(examDate: date) else m,
      ]);
    }
  }

  Future<void> clearExamDate(String materialId) async {
    await Supabase.instance.client
        .from('materials')
        .update({'exam_date': null})
        .eq('id', materialId);

    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncValue.data([
        for (final m in current)
          if (m.id == materialId) m.copyWith(clearExamDate: true) else m,
      ]);
    }
  }

  Future<void> assignToSubject(String materialId, String? subjectId) async {
    await Supabase.instance.client
        .from('materials')
        .update({'subject_id': subjectId})
        .eq('id', materialId);

    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncValue.data([
        for (final m in current)
          if (m.id == materialId)
            m.copyWith(
              subjectId: subjectId,
              clearSubjectId: subjectId == null,
            )
          else
            m,
      ]);
    }
  }
}

final materialsProvider =
    AsyncNotifierProvider<MaterialsNotifier, List<MaterialModel>>(
  MaterialsNotifier.new,
);

/// Fetches a single material by ID — used on the detail screen.
///
/// This is the one query that pulls `raw_text`, so it is also where a document
/// earns its place in the offline cache: opening a material is the clearest
/// signal that the user might want to read it again.
final materialDetailProvider =
    FutureProvider.family<MaterialModel?, String>((ref, id) async {
  return offlineFallback(
    online: () async {
      final response = await Supabase.instance.client
          .from('materials')
          .select('id, title, file_name, status, error_message, raw_text, created_at, exam_date, source')
          .eq('id', id)
          .single();
      final row = Map<String, dynamic>.from(response as Map);

      final text = row['raw_text'];
      if (text is String && text.isNotEmpty) {
        await OfflineStore.putMaterialText(id, text);
      }

      return MaterialModel.fromJson(row);
    },
    cached: () => cachedMaterial(id),
  );
});

/// Rebuild a material from the device: its metadata from the cached list, its
/// text from the text cache if that document is one of the ones being kept.
MaterialModel? cachedMaterial(String id) {
  final rows = OfflineStore.list(kMaterialsList);
  if (rows == null) return null;
  for (final row in rows) {
    if (row['id'] != id) continue;
    return MaterialModel.fromJson({
      ...row,
      'raw_text': OfflineStore.materialText(id),
    });
  }
  return null;
}
