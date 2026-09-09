import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/providers/auth_provider.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';
import '../models/exam_readiness.dart';
import 'exam_readiness_provider.dart';

class ExamCountdown {
  final MaterialModel material;
  final DateTime examDate;
  final int daysLeft;
  final ExamReadiness readiness;

  const ExamCountdown({
    required this.material,
    required this.examDate,
    required this.daysLeft,
    required this.readiness,
  });

  /// Items to master per day to cover the material before the exam.
  int get dailyQuota => readiness.itemsPerDay(daysLeft);

  bool get isToday => daysLeft == 0;
  bool get isUrgent => daysLeft <= 3;
  bool get isSoon => daysLeft <= 7;

  bool get isOnTrack => readiness.isOnTrack(daysLeft);
  String get nextAction => readiness.nextAction(daysLeft);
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

  // Readiness is non-critical decoration on the countdown: if the RPC fails
  // (or predates the migration) the dates and day counts must still render.
  Map<String, ExamReadiness> readiness = const {};
  try {
    readiness = await ref.watch(allExamReadinessProvider.future);
  } catch (_) {
    // Falls through to ExamReadiness.empty per material below.
  }

  return upcoming.map((m) {
    final examDay = _examDay(m.examDate!);
    return ExamCountdown(
      material: m,
      examDate: m.examDate!,
      daysLeft: examDay.difference(today).inDays,
      readiness: readiness[m.id] ?? ExamReadiness.empty(m.id),
    );
  }).toList();
});

DateTime _examDay(DateTime dt) => DateTime(dt.year, dt.month, dt.day);
