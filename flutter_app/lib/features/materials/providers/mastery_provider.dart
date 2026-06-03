import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Mastery percentage (0–100) for a single material.
/// Auto-disposes so it re-fetches each time the detail screen is entered.
final materialMasteryProvider =
    FutureProvider.autoDispose.family<int, String>((ref, materialId) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return 0;

  final result = await Supabase.instance.client.rpc(
    'get_material_mastery',
    params: {'p_user_id': userId, 'p_material_id': materialId},
  );
  return (result as int?) ?? 0;
});

/// materialId → mastery% map for every material belonging to the current user.
/// Used on the materials list screen so one batch RPC replaces N+1 queries.
final allMaterialsMasteryProvider =
    FutureProvider.autoDispose<Map<String, int>>((ref) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return {};

  final rows = await Supabase.instance.client
      .rpc('get_all_materials_mastery', params: {'p_user_id': userId});

  final map = <String, int>{};
  for (final row in rows as List) {
    final mid = row['material_id'] as String?;
    final pct = row['mastery_percentage'] as int?;
    if (mid != null && pct != null) map[mid] = pct;
  }
  return map;
});
