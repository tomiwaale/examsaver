import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';
import '../models/subject_model.dart';

class SubjectsNotifier extends AsyncNotifier<List<SubjectModel>> {
  @override
  Future<List<SubjectModel>> build() async {
    final user = ref.watch(currentUserProvider);
    if (user == null) return [];

    final response = await Supabase.instance.client
        .from('subjects')
        .select('id, name, color_hex, created_at')
        .eq('user_id', user.id)
        .order('created_at', ascending: true);

    return (response as List)
        .map((e) => SubjectModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<SubjectModel> create(String name, String colorHex) async {
    final user = Supabase.instance.client.auth.currentUser!;
    final response = await Supabase.instance.client
        .from('subjects')
        .insert({'user_id': user.id, 'name': name, 'color_hex': colorHex})
        .select()
        .single();
    final subject =
        SubjectModel.fromJson(Map<String, dynamic>.from(response as Map));
    state = AsyncValue.data([...state.valueOrNull ?? [], subject]);
    return subject;
  }

  Future<void> deleteSubject(String subjectId) async {
    await Supabase.instance.client
        .from('subjects')
        .delete()
        .eq('id', subjectId);
    state = AsyncValue.data(
      (state.valueOrNull ?? []).where((s) => s.id != subjectId).toList(),
    );
  }
}

final subjectsProvider =
    AsyncNotifierProvider<SubjectsNotifier, List<SubjectModel>>(
  SubjectsNotifier.new,
);
