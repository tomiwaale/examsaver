/// One row of the chat list: a conversation plus the other participant's
/// profile and the caller's unread count, as returned by `get_conversations()`.
class ConversationSummary {
  final String id;
  final String otherUserId;
  final String otherDisplayName;
  final String? otherUsername;
  final String? otherAvatarUrl;
  final String? lastMessageText;
  final DateTime? lastMessageAt;
  final String? lastSenderId;
  final int unreadCount;

  const ConversationSummary({
    required this.id,
    required this.otherUserId,
    required this.otherDisplayName,
    this.otherUsername,
    this.otherAvatarUrl,
    this.lastMessageText,
    this.lastMessageAt,
    this.lastSenderId,
    required this.unreadCount,
  });

  /// "@handle" when they have one, otherwise their display name.
  String get handle =>
      otherUsername != null ? '@$otherUsername' : otherDisplayName;

  factory ConversationSummary.fromJson(Map<String, dynamic> j) =>
      ConversationSummary(
        id: j['id'] as String,
        otherUserId: j['other_user_id'] as String,
        otherDisplayName: (j['display_name'] as String?) ?? 'Someone',
        otherUsername: j['username'] as String?,
        otherAvatarUrl: j['avatar_url'] as String?,
        lastMessageText: j['last_message_text'] as String?,
        lastMessageAt: j['last_message_at'] == null
            ? null
            : DateTime.parse(j['last_message_at'] as String).toLocal(),
        lastSenderId: j['last_sender_id'] as String?,
        unreadCount: (j['unread_count'] as int?) ?? 0,
      );
}

class DirectMessage {
  final String id;
  final String conversationId;
  final String senderId;
  final String body;
  final DateTime createdAt;
  final DateTime? readAt;

  /// True while an optimistic message is still in flight, so the bubble can be
  /// dimmed until the insert comes back.
  final bool pending;

  const DirectMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.body,
    required this.createdAt,
    this.readAt,
    this.pending = false,
  });

  factory DirectMessage.fromJson(Map<String, dynamic> j) => DirectMessage(
        id: j['id'] as String,
        conversationId: j['conversation_id'] as String,
        senderId: j['sender_id'] as String,
        body: j['body'] as String,
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        readAt: j['read_at'] == null
            ? null
            : DateTime.parse(j['read_at'] as String).toLocal(),
      );
}

/// Short relative stamp for chat lists — "now", "5m", "3h", "2d", "12 Aug".
String formatMessageTime(DateTime? time) {
  if (time == null) return '';
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return 'now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${time.day} ${months[time.month - 1]}';
}
