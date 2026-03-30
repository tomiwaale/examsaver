import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/notification_service.dart';
import '../../auth/providers/auth_provider.dart';

class HomeStats {
  final int streak;
  const HomeStats({required this.streak});
}

/// Fetches profile-level stats (streak) for the current user.
/// Also runs streak reset logic, updates last_seen_at, and schedules
/// streak-related notifications on every app open.
final homeStatsProvider = FutureProvider<HomeStats>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return const HomeStats(streak: 0);

  final sb = Supabase.instance.client;

  // Fetch streak before reset so we can detect a loss
  final before = await sb
      .from('profiles')
      .select('streak')
      .eq('id', user.id)
      .single();
  final streakBefore = (before['streak'] as int?) ?? 0;

  // Reset streak to 0 if user missed yesterday with no active freeze
  await sb.rpc('check_streak_reset', params: {'p_user_id': user.id});

  // Fetch current state after reset
  final after = await sb
      .from('profiles')
      .select('streak, streak_last_date, reminder_time')
      .eq('id', user.id)
      .single();

  final streakNow = (after['streak'] as int?) ?? 0;
  final lastDateRaw = after['streak_last_date'] as String?;
  final reminderTime = (after['reminder_time'] as String?) ?? '09:00';

  // Update last_seen_at (fire and forget)
  sb.rpc('update_last_seen', params: {'p_user_id': user.id}).catchError((_) {});

  // Detect streak loss and notify
  if (streakBefore > 0 && streakNow == 0) {
    await NotificationService.onStreakLost(streakBefore);
  }

  // Schedule notifications for today
  final today = DateTime.now();
  final studiedToday = lastDateRaw != null &&
      DateTime.tryParse(lastDateRaw)?.day == today.day &&
      DateTime.tryParse(lastDateRaw)?.month == today.month &&
      DateTime.tryParse(lastDateRaw)?.year == today.year;

  if (streakNow > 0 && !studiedToday) {
    // Warn at 8 PM if user hasn't studied yet today
    await NotificationService.scheduleStreakAtRisk(streakNow);
  }

  // Reschedule daily reminder for tomorrow at the user's preferred time
  await NotificationService.scheduleDailyReminder(
    time: reminderTime,
    streak: streakNow,
  );

  return HomeStats(streak: streakNow);
});
