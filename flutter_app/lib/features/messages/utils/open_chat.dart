import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/error_messages.dart';
import '../providers/messages_provider.dart';

/// Resolves (creating on first use) the conversation with [userId] and opens
/// it. Surfaces the mutual-follow requirement as a snackbar rather than a
/// crash, since the database rejects non-mutual pairs.
Future<void> openChatWithUser(
  BuildContext context,
  WidgetRef ref,
  String userId, {
  required String title,
}) async {
  try {
    final conversationId = await openConversationWith(userId);
    if (!context.mounted) return;
    ref.invalidate(conversationsProvider);
    context.push('/messages/$conversationId?name=${Uri.encodeComponent(title)}');
  } catch (e) {
    if (!context.mounted) return;
    // The database raises a specific message for the mutual-follow gate;
    // anything else is a genuine failure and shouldn't be mislabelled as one.
    final isGate = e.toString().contains('follow you back');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isGate
            ? 'You can only message people who follow you back.'
            : friendlyError(e,
                context: 'messages', action: 'open this conversation')),
        backgroundColor: AppColors.error,
      ),
    );
  }
}
