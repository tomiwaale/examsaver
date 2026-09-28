import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../../core/services/notification_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/quiz_room_models.dart';

const _roomInviteSelect = '''
  *,
  inviter:inviter_id(display_name),
  room:room_id(
    id,
    host_id,
    code,
    share_token,
    topic,
    material_id,
    material_title,
    question_count,
    time_per_question,
    status,
    max_players,
    started_at,
    completed_at,
    expires_at,
    created_at
  )
''';

final pendingRoomInvitesProvider =
    FutureProvider<List<QuizRoomInvite>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final rows = await Supabase.instance.client
      .from('quiz_room_invites')
      .select(_roomInviteSelect)
      .eq('invitee_id', me.id)
      .order('created_at', ascending: false);

  return (rows as List)
      .map((row) =>
          QuizRoomInvite.fromJson(Map<String, dynamic>.from(row as Map)))
      .where((invite) => invite.canJoin)
      .toList();
});

final unreadRoomInviteCountProvider = FutureProvider<int>((ref) async {
  final invites = await ref.watch(pendingRoomInvitesProvider.future);
  return invites.where((invite) => !invite.isRead).length;
});

/// Rooms the user can jump back into — ones they host or have already joined
/// that are still in the lobby or actively running. This is the re-entry path
/// for someone who created (or joined) a quiz room and then left the app: with
/// no code or share link saved, they'd otherwise have no way back.
final activeRoomsProvider = FutureProvider<List<QuizRoom>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final client = Supabase.instance.client;
  const liveStatuses = ['lobby', 'active'];

  // Rooms I host (RLS: can_view_quiz_room → is_quiz_room_host).
  final hostedRows = await client
      .from('quiz_rooms')
      .select()
      .eq('host_id', me.id)
      .inFilter('status', liveStatuses);

  // Rooms I joined as a player.
  final playerRows = await client
      .from('quiz_room_players')
      .select('room_id')
      .eq('user_id', me.id);
  final joinedRoomIds = (playerRows as List)
      .map((row) => (row as Map)['room_id'] as String)
      .toSet()
      .toList();

  final joinedRows = joinedRoomIds.isEmpty
      ? const <dynamic>[]
      : await client
          .from('quiz_rooms')
          .select()
          .inFilter('id', joinedRoomIds)
          .inFilter('status', liveStatuses);

  // Dedupe (a host is also a player in their own room) by room id.
  final byId = <String, QuizRoom>{};
  for (final row in [...hostedRows as List, ...joinedRows]) {
    final room = QuizRoom.fromJson(Map<String, dynamic>.from(row as Map));
    byId[room.id] = room;
  }

  final now = DateTime.now();
  return byId.values
      // Skip rooms whose time is already up or whose lobby window expired —
      // those are terminal, not resumable.
      .where((room) => !room.isOver)
      .where((room) => room.expiresAt == null || now.isBefore(room.expiresAt!))
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
});

/// Creates invite rows and fires push notifications via the backend.
/// [roomCode] is the short room code (e.g. "ABC123"), not the UUID.
Future<void> createRoomInvites({
  required String roomCode,
  required Iterable<String> inviteeIds,
}) async {
  final session = Supabase.instance.client.auth.currentSession;
  if (session == null) throw Exception('You need to sign in before inviting friends.');

  final uniqueInvitees = inviteeIds
      .map((id) => id.trim())
      .where((id) => id.isNotEmpty)
      .toSet()
      .toList();

  if (uniqueInvitees.isEmpty) return;

  final uri = Uri.parse(
    '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/rooms/$roomCode/invite',
  );

  final res = await BackendAuth.send(
    (token) => http.post(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: json.encode({'invitee_ids': uniqueInvitees}),
    ),
  );

  if (res.statusCode != 200) {
    throw Exception('Failed to send invites (${res.statusCode})');
  }
}

Future<void> markRoomInviteRead(String inviteId, WidgetRef ref) async {
  await Supabase.instance.client.from('quiz_room_invites').update(
      {'read_at': DateTime.now().toUtc().toIso8601String()}).eq('id', inviteId);
  ref.invalidate(pendingRoomInvitesProvider);
  ref.invalidate(unreadRoomInviteCountProvider);
}

final roomInviteSyncProvider = Provider<void>((ref) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return;

  final client = Supabase.instance.client;
  final channel = client.channel('quiz-room-invites:${me.id}')
    ..onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'quiz_room_invites',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'invitee_id',
        value: me.id,
      ),
      callback: (payload) {
        final inviteId = payload.newRecord['id'] as String?;
        if (inviteId != null) {
          unawaited(_showRoomInviteBanner(client, inviteId));
        }
        ref.invalidate(pendingRoomInvitesProvider);
        ref.invalidate(unreadRoomInviteCountProvider);
      },
    )
    ..onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'quiz_room_invites',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'invitee_id',
        value: me.id,
      ),
      callback: (_) {
        ref.invalidate(pendingRoomInvitesProvider);
        ref.invalidate(unreadRoomInviteCountProvider);
      },
    )
    ..subscribe();

  ref.onDispose(() {
    unawaited(channel.unsubscribe());
  });
});

Future<void> _showRoomInviteBanner(
  SupabaseClient client,
  String inviteId,
) async {
  try {
    final row = await client
        .from('quiz_room_invites')
        .select(_roomInviteSelect)
        .eq('id', inviteId)
        .maybeSingle();

    if (row == null) return;

    final invite =
        QuizRoomInvite.fromJson(Map<String, dynamic>.from(row as Map));
    if (!invite.canJoin) return;

    final code = invite.room.code;
    NotificationService.showInviteDialog(
      title: '${invite.inviterName} invited you',
      body:
          '${invite.room.questionCount} questions on ${invite.room.displayTopic}',
      acceptLabel: 'Join Room',
      declineLabel: 'Not now',
      icon: Icons.groups_rounded,
      onAccept: () => NotificationService.navigate('/room/lobby/$code?join=1'),
    );
  } catch (_) {
    // Invite banners are best-effort only.
  }
}
