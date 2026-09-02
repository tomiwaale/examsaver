import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';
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

  @override
  Future<List<MaterialModel>> build() async {
    ref.onDispose(_stopPolling);

    final user = ref.watch(currentUserProvider);
    if (user == null) {
      _stopPolling();
      return [];
    }

    final materials = await _fetch(user.id);
    // A fresh build is a fresh reason to wait — extend the window rather than
    // inheriting a deadline from an earlier upload.
    _pollDeadline = DateTime.now().add(_processingPollWindow);
    _schedulePoll(materials);
    return materials;
  }

  Future<List<MaterialModel>> _fetch(String userId) async {
    final response = await Supabase.instance.client
        .from('materials')
        .select('id, title, file_name, status, error_message, created_at, exam_date, subject_id, source')
        .eq('user_id', userId)
        .order('created_at', ascending: false);

    return (response as List)
        .map((e) => MaterialModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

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
final materialDetailProvider =
    FutureProvider.family<MaterialModel?, String>((ref, id) async {
  final response = await Supabase.instance.client
      .from('materials')
      .select('id, title, file_name, status, error_message, raw_text, created_at, exam_date, source')
      .eq('id', id)
      .single();
  return MaterialModel.fromJson(Map<String, dynamic>.from(response as Map));
});
