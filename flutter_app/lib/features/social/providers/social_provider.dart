import 'dart:async';

import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';

// ── Models ────────────────────────────────────────────────────────────────────

class SuggestedUser {
  final String id;
  final String displayName;
  final String? username;
  final int streak;
  final int xp;
  final String? avatarUrl;

  const SuggestedUser({
    required this.id,
    required this.displayName,
    this.username,
    required this.streak,
    required this.xp,
    this.avatarUrl,
  });

  factory SuggestedUser.fromJson(Map<String, dynamic> j) => SuggestedUser(
        id: j['id'] as String,
        displayName: j['display_name'] as String,
        username: j['username'] as String?,
        streak: (j['streak'] as int?) ?? 0,
        xp: (j['xp'] as int?) ?? 0,
        avatarUrl: j['avatar_url'] as String?,
      );
}

// ── Contacts permission + matching ───────────────────────────────────────────

enum ContactsPermissionStatus { unknown, granted, denied, permanentlyDenied }

class ContactSuggestionsState {
  final ContactsPermissionStatus permission;
  final bool loading;
  final List<SuggestedUser> suggestions;
  final String? error;

  const ContactSuggestionsState({
    this.permission = ContactsPermissionStatus.unknown,
    this.loading = false,
    this.suggestions = const [],
    this.error,
  });

  ContactSuggestionsState copyWith({
    ContactsPermissionStatus? permission,
    bool? loading,
    List<SuggestedUser>? suggestions,
    String? error,
  }) =>
      ContactSuggestionsState(
        permission: permission ?? this.permission,
        loading: loading ?? this.loading,
        suggestions: suggestions ?? this.suggestions,
        error: error,
      );
}

class ContactSuggestionsNotifier
    extends StateNotifier<ContactSuggestionsState> {
  ContactSuggestionsNotifier() : super(const ContactSuggestionsState());

  /// Request contacts permission then load matching users.
  Future<void> requestAndLoad() async {
    final status = await Permission.contacts.status;

    if (status.isPermanentlyDenied) {
      state = state.copyWith(
          permission: ContactsPermissionStatus.permanentlyDenied);
      return;
    }

    if (status.isDenied) {
      final result = await Permission.contacts.request();
      if (!result.isGranted) {
        state = state.copyWith(
            permission: result.isPermanentlyDenied
                ? ContactsPermissionStatus.permanentlyDenied
                : ContactsPermissionStatus.denied);
        return;
      }
    }

    state = state.copyWith(
        permission: ContactsPermissionStatus.granted, loading: true, error: null);
    await _loadSuggestions();
  }

  Future<void> _loadSuggestions() async {
    try {
      // Read device contacts — phones and emails, no photos needed.
      final contacts = await FlutterContacts.getContacts(
        withProperties: true,
        withPhoto: false,
      );

      // Collect and normalise all phone numbers (last 10 digits).
      final phones = <String>{};
      final emails = <String>{};
      for (final contact in contacts) {
        for (final phone in contact.phones) {
          final normalised = _normalise(phone.number);
          if (normalised.length == 10) phones.add(normalised);
        }
        for (final email in contact.emails) {
          final address = email.address.trim().toLowerCase();
          if (address.contains('@')) emails.add(address);
        }
      }

      if (phones.isEmpty && emails.isEmpty) {
        state = state.copyWith(loading: false, suggestions: []);
        return;
      }

      final client = Supabase.instance.client;
      final seen = <String>{};
      final suggestions = <SuggestedUser>[];

      // Match by phone numbers.
      if (phones.isNotEmpty) {
        final phoneResponse = await client
            .rpc('find_users_by_phones', params: {'phone_numbers': phones.toList()});
        for (final e in phoneResponse as List) {
          final user = SuggestedUser.fromJson(Map<String, dynamic>.from(e as Map));
          if (seen.add(user.id)) suggestions.add(user);
        }
      }

      // Match by email addresses — deduplicates against phone results.
      if (emails.isNotEmpty) {
        final emailResponse = await client
            .rpc('find_users_by_emails', params: {'email_addresses': emails.toList()});
        for (final e in emailResponse as List) {
          final user = SuggestedUser.fromJson(Map<String, dynamic>.from(e as Map));
          if (seen.add(user.id)) suggestions.add(user);
        }
      }

      state = state.copyWith(loading: false, suggestions: suggestions);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  /// Remove a user from the suggestions list after they've been followed.
  void removeSuggestion(String userId) {
    state = state.copyWith(
      suggestions: state.suggestions.where((u) => u.id != userId).toList(),
    );
  }

  /// Normalise a phone number to its last 10 digits (the national
  /// significant number), matching profiles.phone_last10 so contacts saved
  /// with or without a leading '+'/country code still match.
  static String _normalise(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^\d]'), '');
    return digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
  }
}

final contactSuggestionsProvider = StateNotifierProvider<
    ContactSuggestionsNotifier, ContactSuggestionsState>(
  (_) => ContactSuggestionsNotifier(),
);

// ── Following users ──────────────────────────────────────────────────────────

/// Users that the current user follows, with their profile stats.
final followingUsersProvider = FutureProvider<List<SuggestedUser>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];
  final response = await Supabase.instance.client
      .from('follows')
      .select('following:following_id(id, display_name, username, streak, xp, avatar_url)')
      .eq('follower_id', me.id);
  return (response as List)
      .map((e) =>
          SuggestedUser.fromJson(Map<String, dynamic>.from(e['following'] as Map)))
      .toList();
});

// ── Following presence (who's online) ────────────────────────────────────────

/// Maps followed-user id -> is currently online. Polls `get_following_presence`
/// every 25s so the Following tab can show a live "online" indicator.
final followingPresenceProvider = StreamProvider<Map<String, bool>>((ref) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return const Stream.empty();

  Future<Map<String, bool>> fetch() async {
    final response = await Supabase.instance.client.rpc('get_following_presence');
    return {
      for (final e in response as List)
        (e['user_id'] as String): (e['is_online'] as bool? ?? false),
    };
  }

  Stream<Map<String, bool>> poll() async* {
    while (true) {
      try {
        yield await fetch();
      } catch (_) {
        // Ignore transient errors — the tab just keeps showing the last state.
      }
      await Future.delayed(const Duration(seconds: 25));
    }
  }

  return poll();
});

// ── Leaderboard ───────────────────────────────────────────────────────────────

class LeaderboardEntry {
  final String id;
  final String displayName;
  final String? username;
  final int streak;
  final int xp;
  final bool isMe;
  final String? avatarUrl;

  const LeaderboardEntry({
    required this.id,
    required this.displayName,
    this.username,
    required this.streak,
    required this.xp,
    required this.isMe,
    this.avatarUrl,
  });
}

/// Top users among the people the current user follows + themselves, by XP.
final leaderboardProvider = FutureProvider<List<LeaderboardEntry>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  // Collect following IDs
  final followsResp = await Supabase.instance.client
      .from('follows')
      .select('following_id')
      .eq('follower_id', me.id);
  final followingIds = (followsResp as List)
      .map((e) => e['following_id'] as String)
      .toList();

  final ids = [me.id, ...followingIds];

  final profilesResp = await Supabase.instance.client
      .from('profiles')
      .select('id, display_name, username, streak, xp, avatar_url')
      .inFilter('id', ids)
      .order('xp', ascending: false);

  return (profilesResp as List).map((e) {
    final m = Map<String, dynamic>.from(e as Map);
    return LeaderboardEntry(
      id: m['id'] as String,
      displayName: m['display_name'] as String,
      username: m['username'] as String?,
      streak: (m['streak'] as int?) ?? 0,
      xp: (m['xp'] as int?) ?? 0,
      isMe: m['id'] == me.id,
      avatarUrl: m['avatar_url'] as String?,
    );
  }).toList();
});

// ── IDs the current user follows ─────────────────────────────────────────────

/// Set of user IDs that the current user is following. Used to show
/// Follow vs Unfollow in the Discover / search results cards.
final followingIdsProvider = FutureProvider<Set<String>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return {};
  final response = await Supabase.instance.client
      .from('follows')
      .select('following_id')
      .eq('follower_id', me.id);
  return {for (final e in response as List) e['following_id'] as String};
});

// ── Follow / Unfollow ────────────────────────────────────────────────────────

/// Tracks which userIds are currently being followed (in-flight).
final _followingInProgressProvider =
    StateProvider<Set<String>>((_) => {});

/// Follow a user, refresh social providers, and notify the target via FCM.
Future<void> followUser(String targetId, WidgetRef ref) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;

  ref.read(_followingInProgressProvider.notifier).update((s) => {...s, targetId});
  try {
    await Supabase.instance.client.from('follows').insert({
      'follower_id': me.id,
      'following_id': targetId,
    });
    ref.read(contactSuggestionsProvider.notifier).removeSuggestion(targetId);
    ref.invalidate(followingUsersProvider);
    ref.invalidate(followingIdsProvider);
    ref.invalidate(leaderboardProvider);

    // Fire-and-forget: notify the followed user via edge function.
    _sendFollowNotification(targetId);
  } finally {
    ref.read(_followingInProgressProvider.notifier).update((s) {
      final copy = {...s};
      copy.remove(targetId);
      return copy;
    });
  }
}

Future<void> _sendFollowNotification(String targetId) async {
  try {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) return;
    final url = Uri.parse(
        '${AppConstants.supabaseUrl}/functions/v1/send-follow-notification');
    await BackendAuth.send(
      (token) => http.post(
        url,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: '{"target_user_id":"$targetId"}',
      ),
    );
  } catch (_) {
    // Non-critical — notification failure should not surface to the user.
  }
}

/// Returns true while a follow/unfollow request for [targetId] is in flight.
bool isFollowingInProgress(String targetId, WidgetRef ref) =>
    ref.watch(_followingInProgressProvider).contains(targetId);

// ── Username search ───────────────────────────────────────────────────────────

/// Searches users by username prefix. Empty query returns an empty list.
final usernameSearchProvider =
    FutureProvider.family<List<SuggestedUser>, String>((ref, query) async {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return [];
  final response = await Supabase.instance.client
      .rpc('search_users_by_username', params: {'query': q});
  return (response as List)
      .map((e) => SuggestedUser.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
});

/// Unfollow a user and refresh social providers.
Future<void> unfollowUser(String targetId, WidgetRef ref) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;

  ref.read(_followingInProgressProvider.notifier).update((s) => {...s, targetId});
  try {
    await Supabase.instance.client
        .from('follows')
        .delete()
        .eq('follower_id', me.id)
        .eq('following_id', targetId);
    ref.invalidate(followingUsersProvider);
    ref.invalidate(followingIdsProvider);
    ref.invalidate(leaderboardProvider);
  } finally {
    ref.read(_followingInProgressProvider.notifier).update((s) {
      final copy = {...s};
      copy.remove(targetId);
      return copy;
    });
  }
}

/// Tab positions inside the social screen.
class SocialTabs {
  SocialTabs._();

  static const int friends = 0;
  static const int discover = 1;
  static const int inbox = 2;
  static const int compete = 3;

  /// Query-parameter spelling of each tab, so a link can name where it lands
  /// instead of carrying a bare index that means nothing in a URL.
  static const Map<String, int> byName = {
    'friends': friends,
    'discover': discover,
    'inbox': inbox,
    'compete': compete,
  };

  /// `/social?tab=inbox` — the way to open the social screen on a given tab
  /// from anywhere else in the app.
  static String route(int tab) {
    final name = byName.entries.firstWhere((e) => e.value == tab).key;
    return '/social?tab=$name';
  }
}

/// Switches the social screen's tab from *within* that screen. Navigating in
/// from elsewhere uses [SocialTabs.route] instead: the destination then rides
/// along with the navigation itself, so it cannot be dropped by a failed write
/// before the `go` call, or consumed by the wrong screen instance.
final socialOpenTabProvider = StateProvider<int?>((ref) => null);

/// "1 day streak" / "4 day streak" — pluralised so rows don't read "1 days".
String formatStreak(int days) =>
    '$days day${days == 1 ? '' : 's'} streak';

// ── New followers ────────────────────────────────────────────────────────────

/// Someone who followed the current user, for the "New followers" section of
/// the inbox. [seen] is false until the inbox has been opened.
class FollowerNotification {
  final String userId;
  final String displayName;
  final String? username;
  final String? avatarUrl;
  final DateTime createdAt;
  final bool seen;

  const FollowerNotification({
    required this.userId,
    required this.displayName,
    this.username,
    this.avatarUrl,
    required this.createdAt,
    required this.seen,
  });

  String get handle => username != null ? '@$username' : displayName;
}

/// People who followed the current user, newest first.
final newFollowersProvider =
    FutureProvider<List<FollowerNotification>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return [];

  final rows = await Supabase.instance.client
      .from('follows')
      .select(
          'created_at, seen_at, follower:follower_id(id, display_name, username, avatar_url)')
      .eq('following_id', me.id)
      .order('created_at', ascending: false)
      .limit(50);

  return (rows as List).map((e) {
    final m = Map<String, dynamic>.from(e as Map);
    final f = Map<String, dynamic>.from(m['follower'] as Map);
    return FollowerNotification(
      userId: f['id'] as String,
      displayName: (f['display_name'] as String?) ?? 'Someone',
      username: f['username'] as String?,
      avatarUrl: f['avatar_url'] as String?,
      createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
      seen: m['seen_at'] != null,
    );
  }).toList();
});

/// Followers the user hasn't acknowledged yet — feeds the Inbox badge.
final unseenFollowerCountProvider = FutureProvider<int>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return 0;

  final rows = await Supabase.instance.client
      .from('follows')
      .select('follower_id')
      .eq('following_id', me.id)
      .isFilter('seen_at', null);
  return (rows as List).length;
});

/// Marks every pending "new follower" as seen. Called when the inbox opens —
/// the cards stay visible, they just stop counting toward the badge.
Future<void> markFollowersSeen(WidgetRef ref) async {
  final me = ref.read(currentUserProvider);
  if (me == null) return;
  try {
    await Supabase.instance.client
        .from('follows')
        .update({'seen_at': DateTime.now().toUtc().toIso8601String()})
        .eq('following_id', me.id)
        .isFilter('seen_at', null);
    ref.invalidate(unseenFollowerCountProvider);
  } catch (_) {
    // Non-critical: the badge will clear on the next successful attempt.
  }
}

/// Live "someone followed you" updates, so the inbox badge moves while the app
/// is open rather than only on the next cold start.
final followSyncProvider = Provider<void>((ref) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return;

  final channel = Supabase.instance.client
      .channel('follows:${me.id}')
    ..onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'follows',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'following_id',
        value: me.id,
      ),
      callback: (_) {
        ref.invalidate(newFollowersProvider);
        ref.invalidate(unseenFollowerCountProvider);
        ref.invalidate(followerIdsProvider);
      },
    )
    ..subscribe();

  ref.onDispose(() => unawaited(channel.unsubscribe()));
});

/// IDs of everyone who follows the current user. Combined with
/// [followingIdsProvider] this identifies mutuals, who can be messaged.
final followerIdsProvider = FutureProvider<Set<String>>((ref) async {
  final me = ref.watch(currentUserProvider);
  if (me == null) return {};
  final rows = await Supabase.instance.client
      .from('follows')
      .select('follower_id')
      .eq('following_id', me.id);
  return {for (final e in rows as List) e['follower_id'] as String};
});
