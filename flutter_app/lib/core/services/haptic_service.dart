import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

// ─────────────────────────────────────────────────────────────────────────────
// HapticService
//
// Named vibration patterns for key app moments.
// Falls back to Flutter's HapticFeedback if the device has no vibrator.
// ─────────────────────────────────────────────────────────────────────────────

class HapticService {
  HapticService._();

  static Future<bool> get _hasVibrator async =>
      await Vibration.hasVibrator();

  // ── Streak incremented ────────────────────────────────────────────────────
  // Two quick punchy buzzes — "yes, you did it"
  static Future<void> streakIncrement() async {
    if (await _hasVibrator) {
      await Vibration.vibrate(
        pattern: [0, 80, 60, 80],
        intensities: [0, 200, 0, 200],
      );
    } else {
      await HapticFeedback.mediumImpact();
    }
  }

  // ── Streak milestone (7 / 14 / 30 / 50 / 100 days) ───────────────────────
  // A celebration rumble — longer, more intense
  static Future<void> streakMilestone() async {
    if (await _hasVibrator) {
      await Vibration.vibrate(
        pattern: [0, 100, 50, 100, 50, 300],
        intensities: [0, 180, 0, 220, 0, 255],
      );
    } else {
      await HapticFeedback.heavyImpact();
      await Future.delayed(const Duration(milliseconds: 150));
      await HapticFeedback.heavyImpact();
    }
  }

  // ── Streak lost ───────────────────────────────────────────────────────────
  // Single heavy thud — conveys loss
  static Future<void> streakLost() async {
    if (await _hasVibrator) {
      await Vibration.vibrate(duration: 400, amplitude: 255);
    } else {
      await HapticFeedback.heavyImpact();
    }
  }

  // ── Streak freeze activated ───────────────────────────────────────────────
  // Short single buzz — reassuring, not alarming
  static Future<void> freezeActivated() async {
    if (await _hasVibrator) {
      await Vibration.vibrate(duration: 60, amplitude: 160);
    } else {
      await HapticFeedback.lightImpact();
    }
  }

  // ── Generic light tap (button press, toggle) ──────────────────────────────
  static Future<void> lightTap() async {
    await HapticFeedback.lightImpact();
  }
}
