import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/skeleton.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/message_models.dart';
import '../providers/messages_provider.dart';

/// The chat list, reached from the message icon in the Social header.
class ConversationsScreen extends ConsumerWidget {
  const ConversationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(conversationsProvider);
    final me = ref.watch(currentUserProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Messages'),
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () => ref.refresh(conversationsProvider.future),
        child: async.when(
          loading: () => ListView(children: const [SkeletonList(count: 6)]),
          error: (e, _) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
            children: [
              Text(
                friendlyError(e, context: 'messages', action: 'load messages'),
                textAlign: TextAlign.center,
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
          data: (conversations) {
            if (conversations.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(32, 80, 32, 32),
                children: [
                  const Icon(Icons.forum_outlined,
                      color: AppColors.textMuted, size: 44),
                  const SizedBox(height: 14),
                  const Text('No messages yet',
                      textAlign: TextAlign.center,
                      style: AppTextStyles.headingSmall),
                  const SizedBox(height: 6),
                  Text(
                    'You can message anyone who follows you back. Open their '
                    'profile from Friends and tap Message.',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              );
            }

            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: conversations.length,
              separatorBuilder: (_, __) => Container(
                color: AppColors.surface,
                child: const Padding(
                  padding: EdgeInsets.only(left: 68),
                  child: Divider(
                      height: 1, thickness: 1, color: AppColors.divider),
                ),
              ),
              itemBuilder: (ctx, i) => _ConversationRow(
                conversation: conversations[i],
                myId: me?.id ?? '',
                isFirst: i == 0,
                isLast: i == conversations.length - 1,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ConversationRow extends StatelessWidget {
  final ConversationSummary conversation;
  final String myId;
  final bool isFirst;
  final bool isLast;

  const _ConversationRow({
    required this.conversation,
    required this.myId,
    required this.isFirst,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final c = conversation;
    final radius = BorderRadius.vertical(
      top: Radius.circular(isFirst ? 16 : 0),
      bottom: Radius.circular(isLast ? 16 : 0),
    );
    final unread = c.unreadCount > 0;
    final sentByMe = c.lastSenderId == myId;
    final preview = c.lastMessageText == null
        ? 'Say hello'
        : (sentByMe ? 'You: ${c.lastMessageText}' : c.lastMessageText!);

    return Material(
      color: AppColors.surface,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: () => context.push('/messages/${c.id}?name=${Uri.encodeComponent(c.handle)}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: AppColors.primaryLight.withValues(alpha: 0.18),
                backgroundImage: c.otherAvatarUrl != null
                    ? CachedNetworkImageProvider(c.otherAvatarUrl!)
                    : null,
                child: c.otherAvatarUrl == null
                    ? Text(
                        c.otherDisplayName.isEmpty
                            ? '?'
                            : c.otherDisplayName[0].toUpperCase(),
                        style: AppTextStyles.labelLarge
                            .copyWith(color: AppColors.primary),
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            c.handle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.labelLarge,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatMessageTime(c.lastMessageAt),
                          style: AppTextStyles.caption.copyWith(
                            color: unread
                                ? AppColors.primary
                                : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.bodySmall.copyWith(
                              color: unread
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary,
                              fontWeight:
                                  unread ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (unread) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${c.unreadCount}',
                              style: AppTextStyles.caption
                                  .copyWith(color: Colors.white),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
