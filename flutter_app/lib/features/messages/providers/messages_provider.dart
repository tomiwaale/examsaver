import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/message_models.dart';

// ── Chat list ────────────────────────────────────────────────────────────────

/// Every conversation that has at least one message, newest first.
final conversationsProvider =
    FutureProvider<List<ConversationSummary>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final rows = await Supabase.instance.client.rpc('get_conversations');
  return (rows as List)
      .map((e) =>
          ConversationSummary.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
});

/// Total unread messages across all conversations — drives the header badge.
final unreadMessageCountProvider = FutureProvider<int>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return 0;
  final count = await Supabase.instance.client.rpc('unread_message_count');
  return (count as int?) ?? 0;
});

/// Keeps the chat list and badge live. Watched by the social screen so an
/// incoming message updates the badge without the user reopening anything.
final messageSyncProvider = Provider<void>((ref) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return;

  final client = Supabase.instance.client;
  final channel = client.channel('direct-messages:${me.id}')
    ..onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'direct_messages',
      callback: (_) {
        ref.invalidate(conversationsProvider);
        ref.invalidate(unreadMessageCountProvider);
      },
    )
    ..onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'direct_messages',
      callback: (_) {
        ref.invalidate(conversationsProvider);
        ref.invalidate(unreadMessageCountProvider);
      },
    )
    ..subscribe();

  ref.onDispose(() => unawaited(channel.unsubscribe()));
});

// ── One conversation ─────────────────────────────────────────────────────────

/// Messages in a conversation, oldest first, kept live over realtime.
///
/// Sending inserts an optimistic bubble; the realtime echo replaces it, matched
/// on (sender, body) so the message doesn't briefly appear twice.
class ChatController extends StateNotifier<AsyncValue<List<DirectMessage>>> {
  ChatController(this.conversationId, this.myId)
      : super(const AsyncValue.loading()) {
    _load();
    _listen();
  }

  final String conversationId;
  final String myId;
  RealtimeChannel? _channel;

  SupabaseClient get _sb => Supabase.instance.client;

  Future<void> _load() async {
    try {
      final rows = await _sb
          .from('direct_messages')
          .select()
          .eq('conversation_id', conversationId)
          .order('created_at', ascending: true);

      if (!mounted) return;
      state = AsyncValue.data((rows as List)
          .map((e) => DirectMessage.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList());
      unawaited(markRead());
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  void _listen() {
    _channel = _sb.channel('conversation:$conversationId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'direct_messages',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'conversation_id',
          value: conversationId,
        ),
        callback: (payload) {
          final msg = DirectMessage.fromJson(
              Map<String, dynamic>.from(payload.newRecord));
          _upsert(msg);
          if (msg.senderId != myId) unawaited(markRead());
        },
      )
      ..subscribe();
  }

  void _upsert(DirectMessage msg) {
    final current = state.valueOrNull ?? const <DirectMessage>[];
    if (current.any((m) => m.id == msg.id)) return;

    // Drop the optimistic twin of a message we just sent.
    final withoutPending = current
        .where((m) =>
            !(m.pending && m.senderId == msg.senderId && m.body == msg.body))
        .toList();

    state = AsyncValue.data([...withoutPending, msg]);
  }

  Future<void> send(String rawBody) async {
    final body = rawBody.trim();
    if (body.isEmpty) return;

    final optimistic = DirectMessage(
      id: 'pending-${DateTime.now().microsecondsSinceEpoch}',
      conversationId: conversationId,
      senderId: myId,
      body: body,
      createdAt: DateTime.now(),
      pending: true,
    );
    state = AsyncValue.data([...state.valueOrNull ?? [], optimistic]);

    try {
      final inserted = await _sb
          .from('direct_messages')
          .insert({
            'conversation_id': conversationId,
            'sender_id': myId,
            'body': body,
          })
          .select()
          .single();
      _upsert(DirectMessage.fromJson(Map<String, dynamic>.from(inserted)));
      unawaited(_notifyRecipient(body));
    } catch (e) {
      // Roll the optimistic bubble back out so the user can retry.
      final current = state.valueOrNull ?? const <DirectMessage>[];
      state = AsyncValue.data(
          current.where((m) => m.id != optimistic.id).toList());
      rethrow;
    }
  }

  Future<void> markRead() async {
    try {
      await _sb.rpc('mark_conversation_read',
          params: {'p_conversation_id': conversationId});
    } catch (_) {
      // Read receipts are best-effort.
    }
  }

  Future<void> _notifyRecipient(String body) async {
    try {
      final session = _sb.auth.currentSession;
      if (session == null) return;
      await BackendAuth.send(
        (token) => http.post(
          Uri.parse(
              '${AppConstants.supabaseUrl}/functions/v1/send-message-notification'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: '{"conversation_id":"$conversationId"}',
        ),
      );
    } catch (_) {
      // Push failure must never block the message itself.
    }
  }

  @override
  void dispose() {
    unawaited(_channel?.unsubscribe());
    super.dispose();
  }
}

/// autoDispose so leaving a thread closes its realtime channel. The chat list
/// and badge refresh on their own: mark_conversation_read's UPDATE echoes back
/// through [messageSyncProvider].
final chatControllerProvider = StateNotifierProvider.autoDispose.family<
    ChatController, AsyncValue<List<DirectMessage>>, String>(
  (ref, conversationId) {
    final me = ref.watch(currentUserProvider);
    return ChatController(conversationId, me?.id ?? '');
  },
);

// ── Starting a conversation ──────────────────────────────────────────────────

/// Resolves (creating if needed) the conversation with [otherUserId].
///
/// Throws if the two users don't follow each other — the database enforces the
/// same rule, this just surfaces it early.
Future<String> openConversationWith(String otherUserId) async {
  final id = await Supabase.instance.client
      .rpc('get_or_create_conversation', params: {
    'p_other_user_id': otherUserId,
  });
  return id as String;
}

/// Whether the current user and [otherUserId] follow each other, which is what
/// gates messaging.
final canMessageProvider =
    FutureProvider.family<bool, String>((ref, otherUserId) async {
  final me = ref.watch(currentUserProvider);
  if (me == null || me.id == otherUserId) return false;

  final result = await Supabase.instance.client.rpc(
    'are_mutual_followers',
    params: {'p_a': me.id, 'p_b': otherUserId},
  );
  return result == true;
});
