import 'package:flutter/material.dart';

class BadgeDefinition {
  final String id;
  final String title;
  final String description;
  final String shareText;
  final IconData icon;
  final Color color;

  const BadgeDefinition({
    required this.id,
    required this.title,
    required this.description,
    required this.shareText,
    required this.icon,
    required this.color,
  });
}

class UserBadge {
  final String badgeId;
  final DateTime earnedAt;
  const UserBadge({required this.badgeId, required this.earnedAt});
}

abstract class BadgeId {
  static const firstUpload = 'first_upload';
  static const streak7 = 'streak_7';
  static const streak30 = 'streak_30';
  static const cards100 = 'cards_100';
  static const firstChallengeWin = 'first_challenge_win';
}

const List<BadgeDefinition> allBadges = [
  BadgeDefinition(
    id: BadgeId.firstUpload,
    title: 'First Upload',
    description: 'Upload your first study material',
    shareText: 'Just uploaded my first study material on ExamSaver!',
    icon: Icons.upload_file_rounded,
    color: Color(0xFF2D3186),
  ),
  BadgeDefinition(
    id: BadgeId.streak7,
    title: '7-Day Streak',
    description: 'Study 7 days in a row',
    shareText: 'I just hit a 7-day study streak on ExamSaver!',
    icon: Icons.local_fire_department_rounded,
    color: Color(0xFFFF6B35),
  ),
  BadgeDefinition(
    id: BadgeId.streak30,
    title: '30-Day Streak',
    description: 'Study 30 days in a row',
    shareText: 'I just hit a 30-day streak on ExamSaver! On fire!',
    icon: Icons.whatshot_rounded,
    color: Color(0xFFE25822),
  ),
  BadgeDefinition(
    id: BadgeId.cards100,
    title: '100 Cards Mastered',
    description: 'Answer 100 study cards correctly',
    shareText: 'Just mastered 100 study cards on ExamSaver!',
    icon: Icons.style_rounded,
    color: Color(0xFFD97706),
  ),
  BadgeDefinition(
    id: BadgeId.firstChallengeWin,
    title: 'First Win',
    description: 'Win your first live challenge',
    shareText: 'Just won my first live challenge on ExamSaver!',
    icon: Icons.emoji_events_rounded,
    color: Color(0xFF22C55E),
  ),
];
