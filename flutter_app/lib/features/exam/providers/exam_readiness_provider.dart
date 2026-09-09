import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/exam_readiness.dart';

/// Readiness for one material, whether or not it has an exam date set.
/// Auto-disposes so the score is recomputed each time a detail screen opens.
final examReadinessProvider =
    FutureProvider.autoDispose.family<ExamReadiness, String>(
        (ref, materialId) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return ExamReadiness.empty(materialId);

  final rows = await Supabase.instance.client.rpc(
    'get_exam_readiness',
    params: {'p_user_id': userId, 'p_material_id': materialId},
  );

  final list = rows as List;
  if (list.isEmpty) return ExamReadiness.empty(materialId);
  return ExamReadiness.fromJson(Map<String, dynamic>.from(list.first as Map));
});

/// materialId → readiness for every material with an exam date, in one call.
/// Backs the home countdown card and the exams hub, so neither pays an N+1.
final allExamReadinessProvider =
    FutureProvider.autoDispose<Map<String, ExamReadiness>>((ref) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return {};

  final rows = await Supabase.instance.client.rpc(
    'get_exam_readiness',
    params: {'p_user_id': userId, 'p_material_id': null},
  );

  final map = <String, ExamReadiness>{};
  for (final row in rows as List) {
    final r = ExamReadiness.fromJson(Map<String, dynamic>.from(row as Map));
    map[r.materialId] = r;
  }
  return map;
});
