import 'dart:io' if (dart.library.html) 'package:quizify/core/stubs/io_stub.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/subscription_provider.dart';
import '../screens/paywall_screen.dart';

/// Opens the paywall as a bottom sheet or full screen, then returns true
/// if the user is now on a paid plan (i.e. they upgraded).
Future<bool> _showPaywall(
  BuildContext context,
  WidgetRef ref,
  UpgradeReason reason, {
  String? customMessage,
}) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.92,
      maxChildSize: 0.97,
      minChildSize: 0.6,
      builder: (_, controller) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: PaywallScreen(reason: reason, customMessage: customMessage),
      ),
    ),
  );

  // After the sheet closes, re-read plan state
  await ref.read(subscriptionProvider.notifier).fetchStatus();
  return ref.read(subscriptionProvider).isPaid;
}

// ─────────────────────────────────────────────────────────────────────────────
// Public guard functions — call these BEFORE the feature action
// ─────────────────────────────────────────────────────────────────────────────

/// Returns true if allowed to proceed, false if paywall was shown (and not upgraded).
/// Use: `if (!await UpgradeGuard.checkUploadQuota(context, ref)) return;`
class UpgradeGuard {
  UpgradeGuard._();

  /// Check file size BEFORE uploading. Pass [file] and it will measure it.
  static Future<bool> checkFileSize(
    BuildContext context,
    WidgetRef ref,
    File file,
  ) async {
    final sizeMb = file.lengthSync() / (1024 * 1024);
    return checkFileSizeMb(context, ref, sizeMb);
  }

  /// Check a pre-computed file size in MB (useful on web where dart:io is unavailable).
  static Future<bool> checkFileSizeMb(
    BuildContext context,
    WidgetRef ref,
    double sizeMb,
  ) async {
    final limits = ref.read(planLimitsProvider);
    if (sizeMb <= limits.maxFileSizeMb) return true;

    final nextPlan = limits.maxFileSizeMb <= 5 ? 'Standard (25MB)' : 'Premium (100MB)';
    return _showPaywall(
      context,
      ref,
      UpgradeReason.fileTooLarge,
      customMessage:
          'This file is ${sizeMb.toStringAsFixed(1)}MB. Your plan supports up to '
          '${limits.maxFileSizeMb}MB. Upgrade to $nextPlan.',
    );
  }

  /// Check upload quota BEFORE starting the upload.
  static Future<bool> checkUploadQuota(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final sub = ref.read(subscriptionProvider);
    final remaining = sub.uploadsRemaining;
    // null means unlimited
    if (remaining == null || remaining > 0) return true;

    return _showPaywall(
      context,
      ref,
      UpgradeReason.uploadLimit,
      customMessage:
          "You've used all ${sub.limits.uploadsPerMonth} uploads this month. "
          "Upgrade to get more uploads.",
    );
  }

  /// Gate difficulty selection — called when user taps Medium/Hard.
  static Future<bool> checkDifficulty(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final limits = ref.read(planLimitsProvider);
    if (limits.canSetDifficulty) return true;
    return _showPaywall(context, ref, UpgradeReason.difficultyLocked);
  }

  /// Gate USMLE/clinical mode — called when user toggles clinical questions.
  static Future<bool> checkUsmleMode(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final limits = ref.read(planLimitsProvider);
    if (limits.canUsmleMode) return true;
    return _showPaywall(context, ref, UpgradeReason.usmleMode);
  }

  /// Gate export — called when user taps export PDF/CSV.
  static Future<bool> checkExport(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final limits = ref.read(planLimitsProvider);
    if (limits.canExport) return true;
    return _showPaywall(context, ref, UpgradeReason.exportLocked);
  }

  /// Gate sending shared sets.
  static Future<bool> checkShare(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final limits = ref.read(planLimitsProvider);
    if (limits.canSendSharedSets) return true;
    return _showPaywall(context, ref, UpgradeReason.shareLocked);
  }

  /// Gate analytics screen.
  static Future<bool> checkAnalytics(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final limits = ref.read(planLimitsProvider);
    if (limits.hasAnalytics) return true;
    return _showPaywall(context, ref, UpgradeReason.analyticsLocked);
  }

  /// Gate streak freeze.
  static Future<bool> checkStreakFreeze(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final limits = ref.read(planLimitsProvider);
    if (limits.streakFreezesPerMonth != 0) return true;
    return _showPaywall(context, ref, UpgradeReason.streakFreezeLocked);
  }

  /// Called after receiving HTTP 402 from backend.
  /// Parses the reason from the error body and shows the right paywall copy.
  static Future<bool> handleBackendUpgradeError(
    BuildContext context,
    WidgetRef ref, {
    required String reason,   // matches UpgradeReason backend strings
    required String message,
  }) async {
    final upgradeReason = _reasonFromString(reason);
    return _showPaywall(context, ref, upgradeReason, customMessage: message);
  }

  static UpgradeReason _reasonFromString(String s) => switch (s) {
        'file_too_large' => UpgradeReason.fileTooLarge,
        'upload_limit' => UpgradeReason.uploadLimit,
        'mcq_limit' => UpgradeReason.mcqLimit,
        'flashcard_limit' => UpgradeReason.flashcardLimit,
        'fill_blank_limit' => UpgradeReason.fillBlankLimit,
        'chat_limit' => UpgradeReason.chatLimit,
        'difficulty_locked' => UpgradeReason.difficultyLocked,
        'usmle_locked' => UpgradeReason.usmleMode,
        'export_locked' => UpgradeReason.exportLocked,
        'share_locked' => UpgradeReason.shareLocked,
        'analytics_locked' => UpgradeReason.analyticsLocked,
        'streak_freeze_locked' => UpgradeReason.streakFreezeLocked,
        _ => UpgradeReason.generic,
      };
}
