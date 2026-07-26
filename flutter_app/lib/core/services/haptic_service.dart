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

  static Future<bool> get _hasVibrator async => await Vibration.hasVibrator();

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

  // ── Quiz / session completed ──────────────────────────────────────────────
  // Intensity scales with performance: celebration buzz for high scores,
  // encouraging tap for average, gentle touch for low scores.
  static Future<void> quizComplete(double pct) async {
    if (pct >= 0.8) {
      // Triple crescendo — joy!
      if (await _hasVibrator) {
        await Vibration.vibrate(
          pattern: [0, 60, 40, 80, 40, 220],
          intensities: [0, 160, 0, 200, 0, 255],
        );
      } else {
        await HapticFeedback.heavyImpact();
        await Future.delayed(const Duration(milliseconds: 80));
        await HapticFeedback.mediumImpact();
      }
    } else if (pct >= 0.5) {
      // Single encouraging buzz
      if (await _hasVibrator) {
        await Vibration.vibrate(duration: 90, amplitude: 180);
      } else {
        await HapticFeedback.mediumImpact();
      }
    } else {
      // Gentle tap — don't pile on a low scorer
      await HapticFeedback.lightImpact();
    }
  }

  // ── Correct answer ────────────────────────────────────────────────────────
  // Short, crisp, satisfying — "nailed it"
  static Future<void> answerCorrect() async {
    if (await _hasVibrator) {
      await Vibration.vibrate(duration: 45, amplitude: 160);
    } else {
      await HapticFeedback.lightImpact();
    }
  }

  // ── Wrong answer ──────────────────────────────────────────────────────────
  // A double buzz — noticeable but not punishing
  static Future<void> answerWrong() async {
    if (await _hasVibrator) {
      await Vibration.vibrate(
        pattern: [0, 55, 45, 55],
        intensities: [0, 200, 0, 200],
      );
    } else {
      await HapticFeedback.heavyImpact();
    }
  }

  // ── Selection tick (flashcard flip/rate, option pick) ─────────────────────
  static Future<void> selection() async {
    await HapticFeedback.selectionClick();
  }

  // ── Generic light tap (button press, toggle) ──────────────────────────────
  static Future<void> lightTap() async {
    await HapticFeedback.lightImpact();
  }
}
