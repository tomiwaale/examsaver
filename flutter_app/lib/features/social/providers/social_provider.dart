import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';
import '../../../core/constants/app_constants.dart';

// ── Models ────────────────────────────────────────────────────────────────────

class SuggestedUser {
  final String id;
  final String displayName;
  final String? username;
  final int streak;
  final int xp;

  const SuggestedUser({
    required this.id,
    required this.displayName,
    this.username,
    required this.streak,
    required this.xp,
  });

  factory SuggestedUser.fromJson(Map<String, dynamic> j) => SuggestedUser(
        id: j['id'] as String,
        displayName: j['display_name'] as String,
        username: j['username'] as String?,
        streak: (j['streak'] as int?) ?? 0,
        xp: (j['xp'] as int?) ?? 0,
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
      .select('following:following_id(id, display_name, username, streak, xp)')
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

  const LeaderboardEntry({
    required this.id,
    required this.displayName,
    this.username,
    required this.streak,
    required this.xp,
    required this.isMe,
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
      .select('id, display_name, username, streak, xp')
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
    await http.post(
      url,
      headers: {
        'Authorization': 'Bearer ${session.accessToken}',
        'Content-Type': 'application/json',
      },
      body: '{"target_user_id":"$targetId"}',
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

/// Set to a tab index (0-3) before navigating to social screen to auto-jump
/// to that tab. The SocialScreen resets it to null after consuming.
final socialOpenTabProvider = StateProvider<int?>((ref) => null);
