import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  // Primary brand colors (deep indigo/navy from UI)
  static const Color primary = Color(0xFF2D3186);
  static const Color primaryLight = Color(0xFF4B50C8);
  static const Color primaryDark = Color(0xFF1A1D6E);

  // Accent (cyan/teal from UI progress rings and buttons)
  static const Color accent = Color(0xFF00E5CC);
  static const Color accentLight = Color(0xFF80F2E5);

  // Background
  static const Color background = Color(0xFFF0F4F8);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceVariant = Color(0xFFEEF1F8);

  // Text
  static const Color textPrimary = Color(0xFF1A1D3D);
  static const Color textSecondary = Color(0xFF6B7280);
  static const Color textMuted = Color(0xFFADB5BD);

  // Semantic
  static const Color success = Color(0xFF22C55E);
  static const Color warning = Color(0xFFF59E0B);
  static const Color error = Color(0xFFEF4444);
  static const Color info = Color(0xFF3B82F6);

  // Card difficulty colors (spaced repetition)
  static const Color again = Color(0xFFEF4444);
  static const Color hard = Color(0xFF6B7280);
  static const Color good = Color(0xFF3B82F6);
  static const Color easy = Color(0xFF22C55E);

  // Streak / gamification
  static const Color streakFire = Color(0xFFFF6B35);
  static const Color gold = Color(0xFFFFD700);

  // Divider / border
  static const Color border = Color(0xFFE5E7EB);
  static const Color divider = Color(0xFFF3F4F6);

  // Gradient
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [primaryLight, primary],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient accentGradient = LinearGradient(
    colors: [accent, Color(0xFF00B4D8)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient backgroundGradient = LinearGradient(
    colors: [Color(0xFFF0F4FF), Color(0xFFE8F4F8)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );
}
