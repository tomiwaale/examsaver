import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/notification_service.dart';
import '../../../core/utils/local_date.dart';
import '../../auth/providers/auth_provider.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';
import '../../profile/providers/notification_preferences_provider.dart';

enum HomeMissionAction {
  reviewDueCards,
  studyAllCards,
  generateFlashcards,
  openProcessingMaterial,
  uploadMaterial,
}

class HomeMission {
  final HomeMissionAction action;
  final String? materialId;
  final String? materialTitle;
  final String? flashcardSetId;
  final int dueCards;
  final int decksWithDueCards;
  final int estimatedMinutes;

  const HomeMission({
    required this.action,
    this.materialId,
    this.materialTitle,
    this.flashcardSetId,
    this.dueCards = 0,
    this.decksWithDueCards = 0,
    required this.estimatedMinutes,
  });

  String get title => switch (action) {
        HomeMissionAction.reviewDueCards =>
          'Review $dueCards ${dueCards == 1 ? 'card' : 'cards'} today',
        HomeMissionAction.studyAllCards => 'Nothing due. Keep the momentum.',
        HomeMissionAction.generateFlashcards =>
          'Turn your next note into a study win',
        HomeMissionAction.openProcessingMaterial =>
          'Your next session is almost ready',
        HomeMissionAction.uploadMaterial => 'Start your first learning loop',
      };

  String get subtitle => switch (action) {
        HomeMissionAction.reviewDueCards => decksWithDueCards > 1
            ? 'Clear your queue across $decksWithDueCards decks and protect your streak.'
            : 'Jump back into ${materialTitle ?? 'your deck'} and finish today\'s review.',
        HomeMissionAction.studyAllCards =>
          '${materialTitle ?? 'A saved deck'} is ready whenever you want a short recall session.',
        HomeMissionAction.generateFlashcards =>
          'Use ${materialTitle ?? 'a ready material'} to generate flashcards and start studying in minutes.',
        HomeMissionAction.openProcessingMaterial => materialTitle == null
            ? 'We\'re still preparing your material for practice.'
            : '$materialTitle is still processing. Check in and you can start as soon as it finishes.',
        HomeMissionAction.uploadMaterial =>
          'Add a PDF, image, or note so ExamSaver can build your first daily study session.',
      };

  String get ctaLabel => switch (action) {
        HomeMissionAction.reviewDueCards => 'Do today\'s review',
        HomeMissionAction.studyAllCards => 'Study all cards',
        HomeMissionAction.generateFlashcards => 'Generate flashcards',
        HomeMissionAction.openProcessingMaterial => 'Check progress',
        HomeMissionAction.uploadMaterial => 'Add material',
      };

  /// The facts under the mission title, rendered as one separator-joined line
  /// — how long it takes, then whatever this action makes concrete. Lives here
  /// beside [title] and [subtitle] because it is copy, not layout.
  ///
  /// [subtitle] is the same information as a sentence; a caller shows one or
  /// the other, never both.
  List<String> get metaParts => [
        '$estimatedMinutes min',
        if (decksWithDueCards > 1) '$decksWithDueCards decks',
        if (materialTitle != null) materialTitle!,
      ];
}

class HomeStats {
  final int streak;
  final bool studiedToday;
  final int dueReviews;
  final int readyMaterials;
  final int processingMaterials;
  final HomeMission mission;

  const HomeStats({
    required this.streak,
    required this.studiedToday,
    required this.dueReviews,
    required this.readyMaterials,
    required this.processingMaterials,
    required this.mission,
  });

  String get heroSubtitle {
    if (studiedToday && dueReviews == 0) {
      return 'You\'re caught up for now. A quick extra round keeps recall sharp.';
    }
    if (dueReviews > 0) {
      return 'You\'re $dueReviews ${dueReviews == 1 ? 'card' : 'cards'} away from another daily win.';
    }
    if (readyMaterials > 0) {
      return 'Your next session is ready. Keep the habit warm with a short burst.';
    }
    if (processingMaterials > 0) {
      return 'Your next deck is cooking. We\'ll make sure you have something to return to.';
    }
    return 'Tiny study sessions compound fast. Let\'s make today count.';
  }
}

/// Fetches profile-level stats (streak) for the current user.
/// Also runs streak reset logic, updates last_seen_at, and schedules
/// streak-related notifications on every app open.
final homeStatsProvider = FutureProvider<HomeStats>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) {
    return const HomeStats(
      streak: 0,
      studiedToday: false,
      dueReviews: 0,
      readyMaterials: 0,
      processingMaterials: 0,
      mission: HomeMission(
        action: HomeMissionAction.uploadMaterial,
        estimatedMinutes: 2,
      ),
    );
  }

  final sb = Supabase.instance.client;

  // Two independent chains, run side by side rather than end to end.
  //
  // This used to be eight round trips in a row — materials, streak-before,
  // the reset RPC, streak-after, study sets, due reviews, deck contents, then
  // notification preferences — and the home screen showed a shimmer for the
  // sum of all of them. On a phone with 300ms of latency that is well over two
  // seconds of nothing before the first real pixel.
  //
  // Only the ordering *within* each chain is real: the reset RPC has to sit
  // between the two streak reads to detect a loss, and the mission needs the
  // materials list before it can ask which decks have cards due. Across the
  // two chains there is no dependency at all, so the screen now waits for the
  // slower chain instead of for both.
  final streakChain = () async {
    // Fetch streak before reset so we can detect a loss
    final before =
        await sb.from('profiles').select('streak').eq('id', user.id).single();
    final streakBefore = (before['streak'] as int?) ?? 0;

    // Reset streak to 0 if user missed yesterday with no active freeze.
    // The local date matters: CURRENT_DATE is UTC, so a user east of UTC
    // opening the app just after midnight would otherwise be judged against
    // yesterday.
    await sb.rpc('check_streak_reset', params: {
      'p_user_id': user.id,
      'p_today': localDateString(DateTime.now()),
    });

    // Fetch current state after reset
    final after = await sb
        .from('profiles')
        .select('streak, streak_last_date, reminder_time')
        .eq('id', user.id)
        .single();

    return (before: streakBefore, after: after);
  }();

  final missionChain = () async {
    final materials = await ref.watch(materialsProvider.future);
    final readyMaterials = materials.where((m) => m.isReady).toList();
    final processingMaterials = materials.where((m) => m.isProcessing).toList();
    final mission = await _loadHomeMission(
      sb: sb,
      userId: user.id,
      readyMaterials: readyMaterials,
      processingMaterials: processingMaterials,
    );
    return (
      ready: readyMaterials.length,
      processing: processingMaterials.length,
      mission: mission,
    );
  }();

  // `.wait` rather than two awaits, so a failure in one chain cannot leave the
  // other's error unhandled — but it reports failures as a ParallelWaitError,
  // which friendlyError does not recognise as a network problem. Unwrapped
  // here so a user on a bad connection still gets "check your internet"
  // instead of the generic fallback.
  final (streak, missionResult) =
      await _unwrapParallelErrors(() => (streakChain, missionChain).wait);

  final streakBefore = streak.before;
  final after = streak.after;
  final readyMaterials = missionResult.ready;
  final processingMaterials = missionResult.processing;
  final mission = missionResult.mission;

  final streakNow = (after['streak'] as int?) ?? 0;
  final lastDateRaw = after['streak_last_date'] as String?;
  final reminderTime = (after['reminder_time'] as String?) ?? '09:00';

  // Update last_seen_at (fire and forget)
  sb.rpc('update_last_seen', params: {'p_user_id': user.id}).catchError((_) {});

  // Detect streak loss and notify. Fire and forget: the banner is a side
  // effect of opening the app, not something the screen is waiting to draw.
  if (streakBefore > 0 && streakNow == 0) {
    unawaited(NotificationService.onStreakLost(streakBefore));
  }

  // Schedule notifications for today
  final today = DateTime.now();
  final parsedLastDate =
      lastDateRaw == null ? null : DateTime.tryParse(lastDateRaw);
  final studiedToday = parsedLastDate != null &&
      parsedLastDate.day == today.day &&
      parsedLastDate.month == today.month &&
      parsedLastDate.year == today.year;

  // Notification scheduling: deliberately off the critical path.
  //
  // This block reads the user's preferences over the network and then talks to
  // the OS scheduler, which first has to load the IANA timezone database. None
  // of it changes a single pixel of the home screen, but awaiting it here held
  // the whole screen behind it. It now runs after HomeStats has been handed to
  // the UI.
  unawaited(_scheduleReminders(
    ref: ref,
    streakNow: streakNow,
    studiedToday: studiedToday,
    reminderTime: reminderTime,
    mission: mission,
  ));

  return HomeStats(
    streak: streakNow,
    studiedToday: studiedToday,
    dueReviews: mission.dueCards,
    readyMaterials: readyMaterials,
    processingMaterials: processingMaterials,
    mission: mission,
  );
});

/// Keeps the daily reminder and the streak-at-risk alert in step with what the
/// home screen just worked out. Runs detached from the home load — a failure
/// here must never surface as a broken home screen.
Future<void> _scheduleReminders({
  required Ref ref,
  required int streakNow,
  required bool studiedToday,
  required String reminderTime,
  required HomeMission mission,
}) async {
  try {
    final notifPrefs = await ref.read(notificationPreferencesProvider.future);

    if (notifPrefs.pushEnabled) {
      if (notifPrefs.streakAlerts && streakNow > 0 && !studiedToday) {
        // Warn at 8 PM if user hasn't studied yet today
        await NotificationService.scheduleStreakAtRisk(
          streakNow,
          dueCards: mission.dueCards,
          materialTitle: mission.materialTitle,
        );
      } else if (!notifPrefs.streakAlerts) {
        // User disabled streak alerts — cancel any pending at-risk notification
        await NotificationService.cancelStreakAtRisk();
      }

      if (notifPrefs.dailyReminder) {
        // Reschedule daily reminder for tomorrow at the user's preferred time
        await NotificationService.scheduleDailyReminder(
          time: reminderTime,
          streak: streakNow,
          dueCards: mission.dueCards,
          materialTitle: mission.materialTitle,
        );
      }
    }
  } catch (_) {
    // Notification scheduling is non-critical — don't block home load
  }
}

Future<HomeMission> _loadHomeMission({
  required SupabaseClient sb,
  required String userId,
  required List<MaterialModel> readyMaterials,
  required List<MaterialModel> processingMaterials,
}) async {
  if (readyMaterials.isEmpty) {
    final processing =
        processingMaterials.isEmpty ? null : processingMaterials.first;
    if (processing != null) {
      return HomeMission(
        action: HomeMissionAction.openProcessingMaterial,
        materialId: processing.id,
        materialTitle: processing.title,
        estimatedMinutes: 1,
      );
    }

    return const HomeMission(
      action: HomeMissionAction.uploadMaterial,
      estimatedMinutes: 2,
    );
  }

  final materialById = {
    for (final material in readyMaterials) material.id: material,
  };

  final flashcardSets = await sb
      .from('study_sets')
      .select('id, material_id')
      .inFilter('material_id', materialById.keys.toList())
      .eq('type', 'flashcard')
      .eq('is_archived', false)
      .order('created_at', ascending: false);

  // Only the newest live set per material counts — that is the one the CTA
  // opens, and counting a material's older sets would promise cards the
  // session will never show.
  final setIdByMaterialId = <String, String>{};
  final materialIdBySetId = <String, String>{};

  for (final row in flashcardSets as List) {
    final data = Map<String, dynamic>.from(row as Map);
    final materialId = data['material_id'] as String;
    if (setIdByMaterialId.containsKey(materialId)) continue;
    final setId = data['id'] as String;
    setIdByMaterialId[materialId] = setId;
    materialIdBySetId[setId] = materialId;
  }

  final dueByMaterialId = <String, int>{};
  if (materialIdBySetId.isNotEmpty) {
    final dueRows = await sb
        .from('card_reviews')
        .select('study_set_id, card_id')
        .eq('user_id', userId)
        .inFilter('study_set_id', materialIdBySetId.keys.toList())
        // Must be UTC: a naive local timestamp is read as UTC by Postgres, so
        // east-of-UTC users would count cards that aren't due for hours yet.
        .lte('next_review_at', DateTime.now().toUtc().toIso8601String());

    final rows = [
      for (final row in dueRows as List) Map<String, dynamic>.from(row as Map),
    ];

    // Reviews stranded by a regenerated deck point at cards that no longer
    // exist. They stay past due forever, so counting them advertises a queue
    // the session can't open. Cards are only fetched for decks that have due
    // rows, which keeps the home load off the full deck text.
    final cardIdsBySetId = await _cardIdsForSets(
      sb,
      rows.map((row) => row['study_set_id'] as String).toSet(),
    );

    for (final data in rows) {
      final studySetId = data['study_set_id'] as String;
      final materialId = materialIdBySetId[studySetId];
      if (materialId == null) continue;
      final cardIds = cardIdsBySetId[studySetId];
      if (cardIds != null && !cardIds.contains(data['card_id'] as String?)) {
        continue;
      }
      dueByMaterialId.update(materialId, (count) => count + 1,
          ifAbsent: () => 1);
    }
  }

  if (dueByMaterialId.isNotEmpty) {
    final sortedByPriority = readyMaterials.toList()
      ..sort((a, b) {
        final dueCompare =
            (dueByMaterialId[b.id] ?? 0).compareTo(dueByMaterialId[a.id] ?? 0);
        if (dueCompare != 0) return dueCompare;
        return b.createdAt.compareTo(a.createdAt);
      });

    final primary = sortedByPriority.firstWhere(
      (material) => (dueByMaterialId[material.id] ?? 0) > 0,
    );
    final totalDue =
        dueByMaterialId.values.fold<int>(0, (sum, count) => sum + count);

    return HomeMission(
      action: HomeMissionAction.reviewDueCards,
      materialId: primary.id,
      materialTitle: primary.title,
      flashcardSetId: setIdByMaterialId[primary.id],
      dueCards: totalDue,
      decksWithDueCards: dueByMaterialId.length,
      estimatedMinutes: _estimateMinutes(totalDue),
    );
  }

  final flashcardReady =
      readyMaterials.where((m) => setIdByMaterialId.containsKey(m.id));
  if (flashcardReady.isNotEmpty) {
    final primary = flashcardReady.first;
    return HomeMission(
      action: HomeMissionAction.studyAllCards,
      materialId: primary.id,
      materialTitle: primary.title,
      flashcardSetId: setIdByMaterialId[primary.id],
      estimatedMinutes: 5,
    );
  }

  final primary = readyMaterials.first;
  return HomeMission(
    action: HomeMissionAction.generateFlashcards,
    materialId: primary.id,
    materialTitle: primary.title,
    estimatedMinutes: 4,
  );
}

/// Card ids currently held by each of [setIds], keyed by set id.
Future<Map<String, Set<String>>> _cardIdsForSets(
  SupabaseClient sb,
  Set<String> setIds,
) async {
  if (setIds.isEmpty) return const {};
  final rows = await sb
      .from('study_sets')
      .select('id, items')
      .inFilter('id', setIds.toList());

  return {
    for (final row in rows as List)
      (row as Map)['id'] as String: _cardIdsOf(
        row['id'] as String,
        row['items'],
      ),
  };
}

/// Card ids held by a set's `items`, derived the same way the flashcard
/// session derives them so both agree on which cards still exist.
Set<String> _cardIdsOf(String setId, dynamic items) {
  final ids = <String>{};
  if (items is! List) return ids;
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final rawId = item is Map ? (item['id'] as String?)?.trim() : null;
    ids.add(rawId != null && rawId.isNotEmpty ? rawId : '$setId:$i');
  }
  return ids;
}

int _estimateMinutes(int dueCards) {
  if (dueCards <= 0) return 3;
  return (dueCards / 6).ceil().clamp(3, 20);
}

/// Runs [body], re-throwing the first real error behind a [ParallelWaitError].
///
/// Record `.wait` collects every failure into one wrapper. The UI only ever
/// shows one message, and the useful one is the underlying exception — a
/// SocketException the error copy can recognise, not the wrapper around it.
Future<T> _unwrapParallelErrors<T>(Future<T> Function() body) async {
  try {
    return await body();
  } on ParallelWaitError<Object?, Object?> catch (e) {
    final errors = e.errors;
    if (errors is (AsyncError?, AsyncError?)) {
      final first = errors.$1 ?? errors.$2;
      if (first != null) Error.throwWithStackTrace(first.error, first.stackTrace);
    }
    rethrow;
  }
}
