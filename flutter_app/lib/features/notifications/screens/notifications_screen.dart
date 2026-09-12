import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../challenge/providers/challenge_provider.dart';
import '../../challenge/providers/room_invites_provider.dart';
import '../../messages/providers/messages_provider.dart';
import '../../profile/widgets/profile_ui.dart';
import '../../social/providers/share_provider.dart';
import '../../social/providers/social_provider.dart';
import '../models/app_notification.dart';
import '../providers/dismissed_notifications.dart';
import '../providers/notifications_provider.dart';

/// Everything waiting for the user, in one list: admin messages, challenge and
/// room invites, matches still running, unread DMs, new followers and shared
/// sets. Each row is a pointer — tapping goes to the screen that owns the
/// action, which is also where accept/decline already live.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    // Opening the bell acknowledges what's in it: rows stay, the badge clears.
    // Followers use the same "seen, not dismissed" model, so they clear here too.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      markNotificationsRead(ref);
      markFollowersSeen(ref);
    });
  }

  Future<void> _refresh() async {
    ref.invalidate(storedNotificationsProvider);
    ref.invalidate(pendingChallengesProvider);
    ref.invalidate(activeChallengesProvider);
    ref.invalidate(pendingRoomInvitesProvider);
    ref.invalidate(activeRoomsProvider);
    ref.invalidate(conversationsProvider);
    ref.invalidate(newFollowersProvider);
    ref.invalidate(inboxProvider);
    try {
      await ref.read(storedNotificationsProvider.future);
    } catch (_) {
      // The list renders from whatever sources did resolve.
    }
  }

  /// Clears one row. Stored notifications are deleted outright — they're ours
  /// to delete and it should follow the account. Everything else is derived
  /// from a table that must not be touched (clearing a follower row can't
  /// unfollow anyone), so it is hidden on the device instead.
  Future<void> _clear(NotificationEntry entry) async {
    // Hide it first, in this frame. Dismissible has already taken the tile out
    // of the tree, and Flutter throws if the list it came from still yields
    // that row — which it would for the whole delete round trip below.
    await ref.read(dismissedNotificationsProvider.notifier).dismiss(entry.id);

    const storedPrefix = 'notification:';
    if (entry.id.startsWith(storedPrefix)) {
      await deleteStoredNotification(
        ref,
        entry.id.substring(storedPrefix.length),
      );
    }
  }

  Future<void> _clearAll(List<NotificationEntry> entries) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all notifications?'),
        content: const Text(
          'This empties the list. Invites and messages themselves aren\'t '
          'cancelled — you\'ll still find them in Social and Messages.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear all',
                style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await ref
        .read(dismissedNotificationsProvider.notifier)
        .dismissAll(entries.map((e) => e.id));
    if (!mounted) return;
    await deleteAllStoredNotifications(ref);
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(notificationFeedProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Notifications'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.popOr(AppRoutes.home),
        ),
        actions: [
          if (entries.isNotEmpty)
            TextButton(
              onPressed: () => _clearAll(entries),
              child: Text(
                'Clear all',
                style: AppTextStyles.labelLarge.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _refresh,
        child: entries.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 120),
                  _EmptyNotifications(),
                ],
              )
            : ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: entries.length,
                separatorBuilder: (_, __) => const Divider(
                  height: 1,
                  indent: 68,
                  color: AppColors.border,
                ),
                itemBuilder: (_, i) {
                  final entry = entries[i];
                  return Dismissible(
                    key: ValueKey(entry.id),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) => _clear(entry),
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      color: AppColors.error.withValues(alpha: 0.12),
                      child: const Icon(Icons.clear_rounded,
                          color: AppColors.error, size: 20),
                    ),
                    child: _NotificationTile(entry: entry),
                  );
                },
              ),
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  final NotificationEntry entry;

  const _NotificationTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final route = entry.route;

    return InkWell(
      onTap: route == null ? null : () => context.push(route),
      child: Container(
        color: entry.unread
            ? entry.accent.withValues(alpha: 0.04)
            : Colors.transparent,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // People-shaped rows carry a face; the rest carry their kind's icon.
            if (entry.avatarName != null)
              ProfileAvatar(
                url: entry.avatarUrl,
                name: entry.avatarName!,
                radius: 20,
              )
            else
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: entry.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(entry.icon, color: entry.accent, size: 20),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.labelLarge.copyWith(
                            fontWeight:
                                entry.unread ? FontWeight.w700 : FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _relativeTime(entry.timestamp),
                        style: AppTextStyles.bodySmall.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    entry.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (entry.unread) ...[
              const SizedBox(width: 10),
              Container(
                margin: const EdgeInsets.only(top: 6),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: entry.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyNotifications extends StatelessWidget {
  const _EmptyNotifications();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(
          Icons.notifications_none_rounded,
          size: 56,
          color: AppColors.textMuted.withValues(alpha: 0.6),
        ),
        const SizedBox(height: 14),
        const Text('Nothing new', style: AppTextStyles.headingSmall),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            'Challenges, room invites, messages, new followers and shared sets '
            'all land here.',
            textAlign: TextAlign.center,
            style:
                AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// "now / 5m / 3h / 2d / 12 Mar" — a list this dense can't spare a full date.
String _relativeTime(DateTime time) {
  final diff = DateTime.now().difference(time.toLocal());
  if (diff.inMinutes < 1) return 'now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final local = time.toLocal();
  return '${local.day} ${months[local.month - 1]}';
}
