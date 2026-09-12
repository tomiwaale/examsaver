import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../challenge/providers/challenge_provider.dart';
import '../../messages/providers/messages_provider.dart';
import '../../challenge/providers/room_invites_provider.dart';
import '../../auth/providers/auth_provider.dart'; // currentUserProvider used by FutureProviders
import 'social_provider.dart';

// ── Model ─────────────────────────────────────────────────────────────────────

class SharedSetItem {
  final String id;
  final String senderId;
  final String senderName;
  final String recipientId;
  final String studySetId;
  final String setType;
  final String shareKind;
  final String materialTitle;
  final String? message;
  final DateTime createdAt;
  final bool isRead;

  const SharedSetItem({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.recipientId,
    required this.studySetId,
    required this.setType,
    required this.shareKind,
    required this.materialTitle,
    this.message,
    required this.createdAt,
    required this.isRead,
  });

  factory SharedSetItem.fromJson(Map<String, dynamic> j) => SharedSetItem(
        id: j['id'] as String,
        senderId: j['sender_id'] as String,
        senderName: (j['sender'] as Map<String, dynamic>?)?['display_name']
                as String? ??
            'Someone',
        recipientId: j['recipient_id'] as String,
        studySetId: j['study_set_id'] as String,
        setType: j['set_type'] as String,
        shareKind: (j['share_kind'] as String?) ?? 'share',
        materialTitle: j['material_title'] as String,
        message: j['message'] as String?,
        createdAt: DateTime.parse(j['created_at'] as String),
        isRead: j['read_at'] != null,
      );

  String get typeLabel {
    switch (setType) {
      case 'flashcard':
        return 'Flashcards';
      case 'mcq':
        return 'MCQ Quiz';
      case 'fill_blank':
        return 'Fill in Blank';
      default:
        return 'Summary';
    }
  }

  bool get isChallenge => shareKind == 'challenge';
}

// ── Inbox (received shares) ───────────────────────────────────────────────────

final inboxProvider = FutureProvider<List<SharedSetItem>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final rows = await Supabase.instance.client
      .from('shared_sets')
      .select('*, sender:sender_id(display_name)')
      .eq('recipient_id', me.id)
      .order('created_at', ascending: false);

  return (rows as List)
      .map((e) => SharedSetItem.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
});

/// Count of unread shares — used for badge on Social tab.
final unreadShareCountProvider = FutureProvider<int>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return 0;

  final rows = await Supabase.instance.client
      .from('shared_sets')
      .select('id')
      .eq('recipient_id', me.id)
      .isFilter('read_at', null);

  return (rows as List).length;
});

final socialInboxBadgeCountProvider = Provider<int>((ref) {
  return (ref.watch(unseenFollowerCountProvider).valueOrNull ?? 0) +
      (ref.watch(unreadShareCountProvider).valueOrNull ?? 0) +
      (ref.watch(unreadChallengeInviteCountProvider).valueOrNull ?? 0) +
      (ref.watch(unreadRoomInviteCountProvider).valueOrNull ?? 0) +
      // Rooms and 1-on-1 challenges the user can still jump back into —
      // surfaces a left-behind one on the Social tab so it isn't silently lost.
      // activeChallenges excludes invites received, so nothing is counted twice
      // against unreadChallengeInviteCountProvider above.
      (ref.watch(activeRoomsProvider).valueOrNull?.length ?? 0) +
      (ref.watch(activeChallengesProvider).valueOrNull?.length ?? 0);
});

/// Everything waiting for the user anywhere under Social — the inbox count
/// plus unread DMs, which sit on their own screen behind the Social tab rather
/// than in the inbox list.
///
/// Drives the home bell and the Social nav tab, both of which stand for the
/// whole section. The Inbox *tab* keeps [socialInboxBadgeCountProvider], since
/// badging it for a message that isn't in the inbox would send the user to a
/// list with nothing new in it.
final socialBadgeCountProvider = Provider<int>((ref) {
  return ref.watch(socialInboxBadgeCountProvider) +
      (ref.watch(unreadMessageCountProvider).valueOrNull ?? 0);
});

// ── Mutual followers (eligible recipients) ────────────────────────────────────

/// Users who both follow the current user AND are followed back — share-eligible.
final mutualFollowersProvider =
    FutureProvider<List<SuggestedUser>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final iFollow = await Supabase.instance.client
      .from('follows')
      .select('following_id')
      .eq('follower_id', me.id);

  final iFollowIds =
      (iFollow as List).map((e) => e['following_id'] as String).toSet();

  if (iFollowIds.isEmpty) return [];

  final followMe = await Supabase.instance.client
      .from('follows')
      .select('follower_id')
      .eq('following_id', me.id)
      .inFilter('follower_id', iFollowIds.toList());

  final mutualIds =
      (followMe as List).map((e) => e['follower_id'] as String).toList();

  if (mutualIds.isEmpty) return [];

  final profiles = await Supabase.instance.client
      .from('profiles')
      .select('id, display_name, streak, xp')
      .inFilter('id', mutualIds);

  return (profiles as List)
      .map((e) => SuggestedUser.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
});

// ── Send share ────────────────────────────────────────────────────────────────

Future<void> sendShare({
  required String recipientId,
  required String studySetId,
  required String setType,
  required String shareKind,
  required String materialTitle,
  required String? message,
}) async {
  final me = Supabase.instance.client.auth.currentUser;
  if (me == null) return;

  await Supabase.instance.client.from('shared_sets').insert({
    'sender_id': me.id,
    'recipient_id': recipientId,
    'study_set_id': studySetId,
    'set_type': setType,
    'share_kind': shareKind,
    'material_title': materialTitle,
    if (message != null && message.isNotEmpty) 'message': message,
  });
}

// ── Mark as read ──────────────────────────────────────────────────────────────

Future<void> markShareRead(String shareId, WidgetRef ref) async {
  await Supabase.instance.client
      .from('shared_sets')
      .update({'read_at': DateTime.now().toIso8601String()}).eq('id', shareId);
  ref.invalidate(inboxProvider);
  ref.invalidate(unreadShareCountProvider);
}
