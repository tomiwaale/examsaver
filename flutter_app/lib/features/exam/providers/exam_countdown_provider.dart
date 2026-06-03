import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';

class ExamCountdown {
  final MaterialModel material;
  final DateTime examDate;
  final int daysLeft;
  final int totalCards;

  const ExamCountdown({
    required this.material,
    required this.examDate,
    required this.daysLeft,
    required this.totalCards,
  });

  /// Cards per day needed to complete the deck before the exam.
  /// Returns 0 if no cards are in the deck or exam is today/past.
  int get dailyQuota {
    if (daysLeft <= 0 || totalCards == 0) return 0;
    return (totalCards / daysLeft).ceil();
  }

  bool get isToday => daysLeft == 0;
  bool get isUrgent => daysLeft <= 3;
  bool get isSoon => daysLeft <= 7;
}

/// All upcoming (today + future) exams sorted by nearest first.
final examCountdownsProvider = FutureProvider<List<ExamCountdown>>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return [];

  final materials = await ref.watch(materialsProvider.future);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  final upcoming = materials
      .where((m) => m.examDate != null && !_examDay(m.examDate!).isBefore(today))
      .toList()
    ..sort((a, b) => a.examDate!.compareTo(b.examDate!));

  if (upcoming.isEmpty) return [];

  // Fetch flashcard study sets to get total card counts
  final materialIds = upcoming.map((m) => m.id).toList();
  final cardCountByMaterialId = <String, int>{};

  try {
    final sb = Supabase.instance.client;
    final rows = await sb
        .from('study_sets')
        .select('material_id, items')
        .inFilter('material_id', materialIds)
        .eq('type', 'flashcard');

    for (final row in rows as List) {
      final data = Map<String, dynamic>.from(row as Map);
      final materialId = data['material_id'] as String;
      final items = data['items'];
      int count = 0;
      if (items is List) count = items.length;
      cardCountByMaterialId.putIfAbsent(materialId, () => count);
    }
  } catch (_) {
    // Card count is non-critical — quota simply won't show if this fails
  }

  return upcoming.map((m) {
    final examDay = _examDay(m.examDate!);
    final daysLeft = examDay.difference(today).inDays;
    return ExamCountdown(
      material: m,
      examDate: m.examDate!,
      daysLeft: daysLeft,
      totalCards: cardCountByMaterialId[m.id] ?? 0,
    );
  }).toList();
});

/// The single nearest upcoming exam — null if none.
final nearestExamProvider = FutureProvider<ExamCountdown?>((ref) async {
  final list = await ref.watch(examCountdownsProvider.future);
  return list.isEmpty ? null : list.first;
});

DateTime _examDay(DateTime dt) => DateTime(dt.year, dt.month, dt.day);
