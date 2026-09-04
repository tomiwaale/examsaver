import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// The five things a user can be here to say. The ids are the `category`
/// check-constraint values in migration 086 — keep them in step.
enum FeedbackCategory {
  bug(
    id: 'bug',
    emoji: '🐞',
    title: 'find any bugs or errors?',
    prompt: 'What went wrong?',
    hint:
        'Tell us what you were doing and what happened instead. Screens, subjects, '
        'anything you remember — the more detail, the faster we can fix it.',
    accent: AppColors.error,
  ),
  annoying(
    id: 'annoying',
    emoji: '🙄',
    title: 'something annoying about ExamSaver is…',
    prompt: 'What is getting in your way?',
    hint: 'The thing that makes you sigh every time. We want to hear it.',
    accent: AppColors.warning,
  ),
  love(
    id: 'love',
    emoji: '😍',
    title: 'something i love about ExamSaver is…',
    prompt: 'What is working for you?',
    hint: 'Tell us what to keep — it decides what we build more of.',
    accent: AppColors.success,
  ),
  wish(
    id: 'wish',
    emoji: '🙏',
    title: 'something i wish ExamSaver could do is…',
    prompt: 'What should we build?',
    hint: 'Describe it the way you would use it. No idea is too small.',
    accent: AppColors.primaryLight,
  ),
  general(
    id: 'general',
    emoji: '❓',
    title: 'ask anything / share general feedback',
    prompt: 'What is on your mind?',
    hint: 'Questions, thoughts, anything else you want to tell us.',
    accent: AppColors.info,
  );

  const FeedbackCategory({
    required this.id,
    required this.emoji,
    required this.title,
    required this.prompt,
    required this.hint,
    required this.accent,
  });

  final String id;
  final String emoji;

  /// Card label on the picker screen.
  final String title;

  /// Heading on the compose screen once this category is chosen.
  final String prompt;

  /// Placeholder / helper copy under the text field.
  final String hint;

  final Color accent;

  static FeedbackCategory fromId(String? id) {
    return FeedbackCategory.values.firstWhere(
      (c) => c.id == id,
      orElse: () => FeedbackCategory.general,
    );
  }
}

/// Triage state, owned by the admin dashboard. The app only ever reads it.
enum FeedbackStatus {
  newItem('new', 'Sent'),
  inProgress('in_progress', 'Being looked at'),
  resolved('resolved', 'Resolved'),
  wontFix('wont_fix', 'Closed');

  const FeedbackStatus(this.id, this.label);
  final String id;
  final String label;

  static FeedbackStatus fromId(String? id) {
    return FeedbackStatus.values.firstWhere(
      (s) => s.id == id,
      orElse: () => FeedbackStatus.newItem,
    );
  }
}

class FeedbackModel {
  final String id;
  final FeedbackCategory category;
  final String message;
  final FeedbackStatus status;
  final String? adminNote;
  final DateTime createdAt;

  const FeedbackModel({
    required this.id,
    required this.category,
    required this.message,
    required this.status,
    required this.createdAt,
    this.adminNote,
  });

  factory FeedbackModel.fromJson(Map<String, dynamic> json) {
    return FeedbackModel(
      id: json['id'] as String,
      category: FeedbackCategory.fromId(json['category'] as String?),
      message: json['message'] as String? ?? '',
      status: FeedbackStatus.fromId(json['status'] as String?),
      adminNote: json['admin_note'] as String?,
      createdAt:
          DateTime.tryParse(json['created_at'] as String? ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}
