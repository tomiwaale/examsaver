import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../auth/providers/auth_provider.dart';
import '../../challenge/providers/challenge_provider.dart';
import '../../challenge/providers/room_invites_provider.dart';
import '../../messages/providers/messages_provider.dart';
import '../../social/providers/share_provider.dart';
import '../../social/providers/social_provider.dart';
import '../models/app_notification.dart';
import 'dismissed_notifications.dart';

/// Admin and system messages, newest first. Capped because the bell is a
/// recent-activity view, not an archive.
final storedNotificationsProvider =
    FutureProvider<List<AppNotification>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final rows = await Supabase.instance.client
      .from('notifications')
      .select()
      .eq('user_id', me.id)
      .order('created_at', ascending: false)
      .limit(50);

  return (rows as List)
      .map((row) => AppNotification.fromJson(Map<String, dynamic>.from(row as Map)))
      .toList();
});

/// Keeps the bell live while the app is open, the same way messages and
/// follows already do.
final notificationSyncProvider = Provider<void>((ref) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return;

  final client = Supabase.instance.client;
  final channel = client.channel('notifications:${me.id}')
    ..onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'notifications',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'user_id',
        value: me.id,
      ),
      callback: (_) => ref.invalidate(storedNotificationsProvider),
    )
    ..subscribe();

  ref.onDispose(() => unawaited(channel.unsubscribe()));
});

/// Marks every stored notification read. Opening the bell acknowledges the
/// batch; the rows stay in the list, they just stop counting.
Future<void> markNotificationsRead(WidgetRef ref) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;
  try {
    await Supabase.instance.client.rpc('mark_notifications_read');
    ref.invalidate(storedNotificationsProvider);
  } catch (_) {
    // Non-critical: the badge clears on the next successful attempt.
  }
}

/// Clears one stored notification for good.
///
/// Unlike the derived rows, these are ours to delete — the RLS policy allows a
/// user to delete their own — so clearing is permanent and follows the account
/// to every device rather than living in local state.
Future<void> deleteStoredNotification(WidgetRef ref, String id) async {
  try {
    await Supabase.instance.client.from('notifications').delete().eq('id', id);
  } catch (_) {
    // The row stays; the next clear can try again.
  }
  ref.invalidate(storedNotificationsProvider);
}

/// Clears every stored notification for this user.
Future<void> deleteAllStoredNotifications(WidgetRef ref) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;
  try {
    await Supabase.instance.client
        .from('notifications')
        .delete()
        .eq('user_id', me.id);
  } catch (_) {
    // Same: best effort, the list reloads from whatever survived.
  }
  ref.invalidate(storedNotificationsProvider);
}

/// Everything waiting for the user, in one reverse-chronological list.
///
/// Six sources, each already owned by its own table, flattened to
/// [NotificationEntry] and sorted together. Built with `valueOrNull` rather
/// than awaiting each future so one slow or failing source degrades to a
/// shorter list instead of an empty screen.
final notificationFeedProvider = Provider<List<NotificationEntry>>((ref) {
  final entries = <NotificationEntry>[];

  // ── Admin / system messages ────────────────────────────────────────────────
  for (final n in ref.watch(storedNotificationsProvider).valueOrNull ??
      const <AppNotification>[]) {
    entries.add(NotificationEntry(
      id: 'notification:${n.id}',
      icon: Icons.campaign_rounded,
      accent: AppColors.primary,
      title: n.title,
      subtitle: n.body,
      timestamp: n.createdAt,
      route: n.route,
      unread: !n.isRead,
    ));
  }

  // ── Challenge invites waiting on the user ─────────────────────────────────
  for (final c in ref.watch(pendingChallengesProvider).valueOrNull ?? const []) {
    entries.add(NotificationEntry(
      id: 'challenge-invite:${c.id}',
      icon: Icons.bolt_rounded,
      accent: AppColors.warning,
      title: '${c.challengerName ?? 'Someone'} challenged you',
      subtitle:
          '${c.displayTopic} · ${c.questionCount} questions · ${c.timePerQuestion}s each',
      timestamp: c.createdAt,
      route: '/challenge/invite/${c.id}',
      unread: !c.hasBeenSeen,
    ));
  }

  // ── Challenges the user can still get back into ───────────────────────────
  for (final c in ref.watch(activeChallengesProvider).valueOrNull ?? const []) {
    final live = c.status == 'active';
    entries.add(NotificationEntry(
      id: 'challenge-active:${c.id}',
      icon: live ? Icons.bolt_rounded : Icons.hourglass_top_rounded,
      accent: live ? AppColors.success : AppColors.warning,
      title: live ? 'Match in progress' : 'Waiting to be accepted',
      subtitle: live
          ? '${c.displayTopic} · tap to rejoin'
          : '${c.displayTopic} · ${c.opponentName ?? 'your friend'} hasn\'t answered yet',
      timestamp: c.createdAt,
      route: live ? '/challenge/live/${c.id}' : '/challenge/pending/${c.id}',
      // Already surfaced on Home; here it is context, not a new alert.
      unread: false,
    ));
  }

  // ── Quiz room invites ─────────────────────────────────────────────────────
  for (final i in ref.watch(pendingRoomInvitesProvider).valueOrNull ?? const []) {
    entries.add(NotificationEntry(
      id: 'room-invite:${i.id}',
      icon: Icons.groups_rounded,
      accent: AppColors.accent,
      title: '${i.inviterName} invited you to a quiz room',
      subtitle:
          '${i.room.displayTopic} · ${i.room.questionCount} questions · code ${i.room.code}',
      timestamp: i.createdAt,
      route: '/room/lobby/${i.room.code}?join=1',
      unread: i.readAt == null,
    ));
  }

  // ── Rooms still running ───────────────────────────────────────────────────
  for (final room in ref.watch(activeRoomsProvider).valueOrNull ?? const []) {
    final live = room.status == 'active';
    entries.add(NotificationEntry(
      id: 'room-active:${room.id}',
      icon: live ? Icons.play_circle_rounded : Icons.hourglass_top_rounded,
      accent: live ? AppColors.success : AppColors.accent,
      title: live ? 'Quiz room is live' : 'Quiz room waiting in the lobby',
      subtitle: '${room.displayTopic} · code ${room.code}',
      timestamp: room.createdAt,
      route: live ? '/room/live/${room.code}' : '/room/lobby/${room.code}',
      unread: false,
    ));
  }

  // ── Unread direct messages ────────────────────────────────────────────────
  for (final c in ref.watch(conversationsProvider).valueOrNull ?? const []) {
    if (c.unreadCount == 0) continue;
    entries.add(NotificationEntry(
      id: 'dm:${c.id}',
      icon: Icons.chat_bubble_rounded,
      accent: AppColors.primary,
      title: c.otherDisplayName,
      subtitle: c.lastMessageText ?? 'Sent you a message',
      timestamp: c.lastMessageAt ?? DateTime.now(),
      route: '/messages/${c.id}',
      unread: true,
      avatarUrl: c.otherAvatarUrl,
      avatarName: c.otherDisplayName,
    ));
  }

  // ── New followers ─────────────────────────────────────────────────────────
  for (final f in ref.watch(newFollowersProvider).valueOrNull ?? const []) {
    entries.add(NotificationEntry(
      id: 'follower:${f.userId}',
      icon: Icons.person_add_rounded,
      accent: AppColors.accent,
      title: '${f.displayName} started following you',
      subtitle: f.handle,
      timestamp: f.createdAt,
      route: '/social/user/${f.userId}',
      unread: !f.seen,
      avatarUrl: f.avatarUrl,
      avatarName: f.displayName,
    ));
  }

  // ── Study sets shared with the user ───────────────────────────────────────
  for (final s in ref.watch(inboxProvider).valueOrNull ?? const []) {
    entries.add(NotificationEntry(
      id: 'share:${s.id}',
      icon: Icons.menu_book_rounded,
      accent: AppColors.primary,
      title: '${s.senderName} shared a study set',
      subtitle: s.message?.isNotEmpty == true
          ? '${s.materialTitle} · "${s.message}"'
          : s.materialTitle,
      timestamp: s.createdAt,
      route: SocialTabs.route(SocialTabs.inbox),
      unread: !s.isRead,
    ));
  }

  // Rows the user cleared. Derived rows can only be hidden locally — clearing
  // a follower notification must not unfollow anyone — so the filter happens
  // here rather than at the source.
  final dismissed = ref.watch(dismissedNotificationsProvider);
  entries.removeWhere((entry) => isDismissed(dismissed, entry));

  entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  return entries;
});

/// The bell's badge: the unread rows actually listed in the feed.
///
/// Derived from [notificationFeedProvider] rather than from the cheap count
/// queries, because clearing has to clear the bell: a dismissed row is hidden
/// locally, which no server-side count knows about, so a count-based badge
/// would sit there unclearable. The cost is that the conversation list, the
/// follower list and the share inbox load with the home screen instead of on
/// first open — three small queries, against a badge that would otherwise lie.
///
/// Rooms and challenges already in flight are listed but never counted. They
/// are context, not news, and a badge that never clears is one people stop
/// reading.
final notificationBadgeCountProvider = Provider<int>((ref) {
  return ref.watch(notificationFeedProvider).where((e) => e.unread).length;
});
