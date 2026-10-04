import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The generated quiz a new learner still needs to finish. Keeping this small
/// bit of state means closing the app mid-quiz resumes the same questions
/// rather than charging the account for a second generated set.
class FirstRunQuiz {
  final String materialId;
  final String studySetId;
  final String? materialTitle;
  final bool ungroundedTopic;

  const FirstRunQuiz({
    required this.materialId,
    required this.studySetId,
    this.materialTitle,
    this.ungroundedTopic = false,
  });

  Map<String, dynamic> toJson() => {
        'material_id': materialId,
        'study_set_id': studySetId,
        'material_title': materialTitle,
        'ungrounded_topic': ungroundedTopic,
      };

  static FirstRunQuiz? fromJson(Object? value) {
    if (value is! Map) return null;
    final materialId = value['material_id'] as String?;
    final studySetId = value['study_set_id'] as String?;
    if (materialId == null || materialId.isEmpty ||
        studySetId == null || studySetId.isEmpty) {
      return null;
    }
    return FirstRunQuiz(
      materialId: materialId,
      studySetId: studySetId,
      materialTitle: value['material_title'] as String?,
      ungroundedTopic: value['ungrounded_topic'] as bool? ?? false,
    );
  }
}

class OnboardingService {
  OnboardingService._();

  static const _completedKey = 'onboarding_completed';
  static const _firstRunKey = 'first_run_completed';
  static const _activeFirstQuizKey = 'active_first_run_quiz';
  static const _goalKey = 'onboarding_goal';
  static const _subjectsKey = 'onboarding_subjects';

  static Future<bool> hasCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_completedKey) ?? false;
  }

  static Future<void> markCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_completedKey, true);
  }

  static Future<bool> hasCompletedFirstRun() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_firstRunKey) ?? false;
  }

  static Future<void> markFirstRunCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_firstRunKey, true);
    await prefs.remove(_activeFirstQuizKey);
  }

  static Future<void> saveActiveFirstQuiz(FirstRunQuiz quiz) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_activeFirstQuizKey, jsonEncode(quiz.toJson()));
  }

  static Future<FirstRunQuiz?> activeFirstQuiz() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_activeFirstQuizKey);
    if (raw == null) return null;
    try {
      return FirstRunQuiz.fromJson(jsonDecode(raw));
    } catch (_) {
      await prefs.remove(_activeFirstQuizKey);
      return null;
    }
  }

  static Future<void> clearActiveFirstQuiz() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_activeFirstQuizKey);
  }

  // ── Onboarding answers ───────────────────────────────────────────────────
  // Goal and subjects are chosen before an account exists, so they wait here
  // until profile setup can write them to `profiles` (migration 113). They
  // stay afterwards too: the first-run screen reads them for topic ideas
  // without a round trip.

  /// One of 'ace_exams' | 'master_skill' | 'daily_habit' — the values the
  /// profiles check constraint accepts.
  static Future<void> saveGoal(String goal) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_goalKey, goal);
  }

  static Future<String?> goal() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_goalKey);
  }

  static Future<void> saveSubjects(List<String> subjects) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_subjectsKey, subjects);
  }

  static Future<List<String>> subjects() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_subjectsKey) ?? const [];
  }
}
