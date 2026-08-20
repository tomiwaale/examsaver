import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';
import '../models/material_model.dart';

class MaterialsNotifier extends AsyncNotifier<List<MaterialModel>> {
  @override
  Future<List<MaterialModel>> build() async {
    final user = ref.watch(currentUserProvider);
    if (user == null) return [];

    final response = await Supabase.instance.client
        .from('materials')
        .select('id, title, file_name, status, error_message, created_at, exam_date, subject_id, source')
        .eq('user_id', user.id)
        .order('created_at', ascending: false);

    return (response as List)
        .map((e) => MaterialModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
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
