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
        .select('id, title, file_name, status, error_message, created_at')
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
      .select('id, title, file_name, status, error_message, raw_text, created_at')
      .eq('id', id)
      .single();
  return MaterialModel.fromJson(Map<String, dynamic>.from(response as Map));
});
