import 'dart:async';
import 'dart:io'
    if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../materials/utils/link_kind.dart';
import '../providers/subscription_provider.dart';
import '../screens/paywall_screen.dart';

/// Opens the paywall as a bottom sheet, then refreshes subscription state.
/// Callers must re-check their specific feature limit after awaiting this.
Future<void> _showPaywall(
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

  // Refresh so callers see the latest plan limits.
  await ref.read(subscriptionProvider.notifier).fetchStatus();
}

// ─────────────────────────────────────────────────────────────────────────────
// Public guard functions — call these BEFORE the feature action
// ─────────────────────────────────────────────────────────────────────────────

/// Returns true if allowed to proceed, false if paywall was shown (and not upgraded).
/// Use: `if (!await UpgradeGuard.checkUploadQuota(context, ref)) return;`
class UpgradeGuard {
  UpgradeGuard._();

  /// Waits up to 4 s for the subscription fetch to complete before gating.
  static Future<void> _awaitLoad(WidgetRef ref) async {
    for (var i = 0; i < 40; i++) {
      if (!ref.read(subscriptionProvider).isLoading) return;
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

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
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (sizeMb <= ref.read(planLimitsProvider).maxFileSizeMb) return true;

    final limits = ref.read(planLimitsProvider);
    final nextPlan =
        limits.maxFileSizeMb <= 5 ? 'Standard (25MB)' : 'Premium (100MB)';
    await _showPaywall(
      context,
      ref,
      UpgradeReason.fileTooLarge,
      customMessage:
          'This file is ${sizeMb.toStringAsFixed(1)}MB. Your plan supports up to '
          '${limits.maxFileSizeMb}MB. Upgrade to $nextPlan.',
    );
    return sizeMb <= ref.read(planLimitsProvider).maxFileSizeMb;
  }

  /// Check upload quota BEFORE starting the upload.
  static Future<bool> checkUploadQuota(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    final sub = ref.read(subscriptionProvider);
    final remaining = sub.uploadsRemaining;
    if (remaining == null || remaining > 0) return true;

    await _showPaywall(
      context,
      ref,
      UpgradeReason.uploadLimit,
      customMessage:
          "You've used all ${sub.limits.uploadsPerMonth} uploads this month. "
          "Upgrade to get more uploads.",
    );
    final updated = ref.read(subscriptionProvider);
    return updated.uploadsRemaining == null ||
        (updated.uploadsRemaining ?? 0) > 0;
  }

  /// Gate a recording before the microphone opens.
  ///
  /// Checked on the way in rather than on the way out: a student who has run
  /// out should find that out before they start, not after recording a whole
  /// lecture and watching a 40 MB upload fail. The server checks again against
  /// the declared duration — this is the half that saves them the wasted
  /// recording.
  static Future<bool> checkNoteMinutes(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    final sub = ref.read(subscriptionProvider);
    final remaining = sub.noteMinutesRemaining;
    if (remaining == null || remaining > 0) return true;

    await _showPaywall(
      context,
      ref,
      UpgradeReason.noteMinutesLimit,
      customMessage:
          "You've used all ${sub.limits.noteMinutesPerMonth} recording "
          "minutes this month. Upgrade to keep recording.",
    );
    final updated = ref.read(subscriptionProvider);
    return updated.noteMinutesRemaining == null ||
        (updated.noteMinutesRemaining ?? 0) > 0;
  }

  /// Gate difficulty selection — called when user taps Medium/Hard.
  static Future<bool> checkDifficulty(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).canSetDifficulty) return true;
    await _showPaywall(context, ref, UpgradeReason.difficultyLocked);
    return ref.read(planLimitsProvider).canSetDifficulty;
  }

  /// Gate a requested question count.
  ///
  /// `enforce_mcq_count` on the backend silently clamps to the plan limit, so
  /// without this a free user picks 20 questions and is handed 15 with no
  /// explanation.
  static Future<bool> checkMcqCount(
    BuildContext context,
    WidgetRef ref,
    int count,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (count <= ref.read(planLimitsProvider).mcqPerDoc) return true;
    await _showPaywall(context, ref, UpgradeReason.mcqLimit);
    return count <= ref.read(planLimitsProvider).mcqPerDoc;
  }

  /// Gate USMLE/clinical mode — called when user toggles clinical questions.
  static Future<bool> checkUsmleMode(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).canUsmleMode) return true;
    await _showPaywall(context, ref, UpgradeReason.usmleMode);
    return ref.read(planLimitsProvider).canUsmleMode;
  }

  /// Gate YouTube links — called before submitting an Add-a-Link URL.
  ///
  /// Non-YouTube links (webpages, Google Docs/Slides, direct audio/video) are
  /// free, so this only gates when [url] actually points at YouTube.
  static Future<bool> checkYoutubeImport(
    BuildContext context,
    WidgetRef ref,
    String url,
  ) async {
    if (!isYoutubeUrl(url)) return true;
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).canYoutubeImport) return true;
    await _showPaywall(context, ref, UpgradeReason.youtubeLocked);
    return ref.read(planLimitsProvider).canYoutubeImport;
  }

  /// Gate export — called when user taps export PDF/CSV.
  static Future<bool> checkExport(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).canExport) return true;
    await _showPaywall(context, ref, UpgradeReason.exportLocked);
    return ref.read(planLimitsProvider).canExport;
  }

  /// Gate sending shared sets.
  static Future<bool> checkShare(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).canSendSharedSets) return true;
    await _showPaywall(context, ref, UpgradeReason.shareLocked);
    return ref.read(planLimitsProvider).canSendSharedSets;
  }

  /// Gate analytics screen.
  static Future<bool> checkAnalytics(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).hasAnalytics) return true;
    await _showPaywall(context, ref, UpgradeReason.analyticsLocked);
    return ref.read(planLimitsProvider).hasAnalytics;
  }

  /// Gate streak freeze.
  static Future<bool> checkStreakFreeze(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).streakFreezesPerMonth != 0) return true;
    await _showPaywall(context, ref, UpgradeReason.streakFreezeLocked);
    return ref.read(planLimitsProvider).streakFreezesPerMonth != 0;
  }

  /// Streak restore is a paid feature. The server re-checks the allowance in
  /// restore_streak(), so this gate is only about showing the paywall before
  /// the user taps into a refusal.
  static Future<bool> checkStreakRestore(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    if (ref.read(planLimitsProvider).streakRestoresPerMonth != 0) return true;
    await _showPaywall(context, ref, UpgradeReason.streakRestoreLocked);
    return ref.read(planLimitsProvider).streakRestoresPerMonth != 0;
  }

  /// Called after receiving HTTP 402 from backend.
  /// Parses the reason from the error body and shows the right paywall copy.
  static Future<bool> handleBackendUpgradeError(
    BuildContext context,
    WidgetRef ref, {
    required String reason,
    required String message,
  }) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;
    final upgradeReason = _reasonFromString(reason);
    await _showPaywall(context, ref, upgradeReason, customMessage: message);
    return ref.read(subscriptionProvider).isPaid;
  }

  /// Check BEFORE starting a case. A session is charged at start and cannot be
  /// part-refunded, so meeting the paywall here is far kinder than meeting it
  /// after the student has chosen a case and read the brief.
  static Future<bool> checkClinicalCase(
      BuildContext context, WidgetRef ref) async {
    await _awaitLoad(ref);
    if (!context.mounted) return false;

    bool hasRoom() {
      final limits = ref.read(planLimitsProvider);
      final cap = limits.clinicalCasesPerMonth;
      if (cap == -1) return true;
      return ref.read(usageProvider).clinicalCasesUsed < cap;
    }

    if (hasRoom()) return true;
    await _showPaywall(context, ref, UpgradeReason.clinicalCaseLimit);
    return hasRoom();
  }

  static UpgradeReason _reasonFromString(String s) => switch (s) {
        'file_too_large' => UpgradeReason.fileTooLarge,
        'upload_limit' => UpgradeReason.uploadLimit,
        'mcq_limit' => UpgradeReason.mcqLimit,
        'flashcard_limit' => UpgradeReason.flashcardLimit,
        'fill_blank_limit' => UpgradeReason.fillBlankLimit,
        'chat_limit' => UpgradeReason.chatLimit,
        'topic_quiz_limit' => UpgradeReason.topicQuizLimit,
        'difficulty_locked' => UpgradeReason.difficultyLocked,
        'usmle_locked' => UpgradeReason.usmleMode,
        'youtube_locked' => UpgradeReason.youtubeLocked,
        'export_locked' => UpgradeReason.exportLocked,
        'share_locked' => UpgradeReason.shareLocked,
        'analytics_locked' => UpgradeReason.analyticsLocked,
        'streak_freeze_locked' => UpgradeReason.streakFreezeLocked,
        'streak_restore_locked' => UpgradeReason.streakRestoreLocked,
        'note_minutes_limit' => UpgradeReason.noteMinutesLimit,
        'clinical_case_limit' => UpgradeReason.clinicalCaseLimit,
        _ => UpgradeReason.generic,
      };
}
