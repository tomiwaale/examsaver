import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/offline/offline_read.dart';
import '../../../core/offline/offline_store.dart';
import '../../auth/providers/auth_provider.dart';
import '../../practice/services/library_sync.dart';
import '../models/subject_model.dart';

class SubjectsNotifier extends AsyncNotifier<List<SubjectModel>> {
  bool _disposed = false;

  @override
  Future<List<SubjectModel>> build() async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);

    final user = ref.watch(currentUserProvider);
    if (user == null) return [];

    final read = _read(user.id);
    final cached = read.cached;
    if (cached == null) return read.fresh;

    // The materials screen groups by subject, so a missing subject list means
    // the whole library renders as one flat pile. Paint the known grouping now
    // and correct it when the refresh lands.
    unawaited(read.fresh.then((subjects) {
      if (_disposed) return;
      state = AsyncData(subjects);
    }, onError: (Object _) {}));

    return cached;
  }

  ({List<SubjectModel>? cached, Future<List<SubjectModel>> fresh}) _read(
    String userId,
  ) {
    return cacheFirst(
      online: () async {
        final response = await Supabase.instance.client
            .from('subjects')
            .select('id, name, color_hex, created_at')
            .eq('user_id', userId)
            .order('created_at', ascending: true);

        // A handful of tiny rows, but the materials screen groups by them —
        // without these the offline library would render as one flat pile.
        await OfflineStore.putList(kSubjectsList, response as List);

        return (response as List)
            .map((e) => SubjectModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      },
      cached: () {
        final rows = OfflineStore.list(kSubjectsList);
        if (rows == null) return null;
        return [for (final row in rows) SubjectModel.fromJson(row)];
      },
    );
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
