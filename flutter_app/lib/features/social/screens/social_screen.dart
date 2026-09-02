import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/skeleton.dart';
import '../../challenge/models/challenge_models.dart';
import '../../challenge/models/quiz_room_models.dart';
import '../../challenge/providers/challenge_provider.dart';
import '../../challenge/providers/room_invites_provider.dart';
import '../../challenge/widgets/active_room_card.dart';
import '../../practice/providers/study_set_provider.dart';
import '../providers/share_provider.dart';
import '../providers/social_provider.dart';
import '../../competitions/screens/competitions_screen.dart';

class SocialScreen extends ConsumerStatefulWidget {
  const SocialScreen({super.key});

  @override
  ConsumerState<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends ConsumerState<SocialScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tab = ref.read(socialOpenTabProvider);
      if (tab != null) {
        _tabs.animateTo(tab);
        ref.read(socialOpenTabProvider.notifier).state = null;
      }
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _shareInvite(BuildContext context) {
    SharePlus.instance.share(
      ShareParams(
        text:
            'Study smarter with ExamSaver! Turn any document into flashcards, quizzes, and summaries powered by AI. Download it here: https://examsaverapp.com',
        subject: 'Join me on ExamSaver',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(socialOpenTabProvider, (_, next) {
      if (next != null) {
        _tabs.animateTo(next);
        ref.read(socialOpenTabProvider.notifier).state = null;
      }
    });
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Social', style: AppTextStyles.headingLarge),
                  IconButton(
                    icon: const Icon(Icons.person_add_rounded,
                        color: AppColors.primary),
                    onPressed: () => _shareInvite(context),
                  ),
                ],
              ),
            ),
            // Rank card
            _RankCard(),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: AppColors.primary,
              unselectedLabelColor: AppColors.textMuted,
              indicatorColor: AppColors.primary,
              indicatorSize: TabBarIndicatorSize.tab,
              labelStyle: AppTextStyles.labelLarge,
              tabs: [
                const Tab(text: 'Following'),
                const Tab(text: 'Leaderboard'),
                const Tab(text: 'Discover'),
                Tab(
                  child: Consumer(builder: (ctx, ref, _) {
                    final count = ref.watch(socialInboxBadgeCountProvider);
                    return count == 0
                        ? const Text('Inbox')
                        : Badge.count(
                            count: count,
                            child: const Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: Text('Inbox'),
                            ),
                          );
                  }),
                ),
                const Tab(text: 'Compete'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _FollowingTab(),
                  _LeaderboardTab(),
                  _DiscoverTab(),
                  _SharedTab(),
                  const CompetitionsScreen(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Rank header card ─────────────────────────────────────────────────────────

class _RankCard extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final leaderboardAsync = ref.watch(leaderboardProvider);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: AppColors.primaryGradient,
          borderRadius: BorderRadius.circular(18),
        ),
        child: leaderboardAsync.when(
          loading: () => const SizedBox(
            height: 60,
            child: Center(
              child: CircularProgressIndicator(
                  color: Colors.white54, strokeWidth: 2),
            ),
          ),
          error: (_, __) => Text('Could not load rank',
              style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
          data: (entries) {
            final myIndex = entries.indexWhere((e) => e.isMe);
            final rank = myIndex == -1 ? '--' : '#${myIndex + 1}';
            return Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your Rank',
                        style: AppTextStyles.overline
                            .copyWith(color: Colors.white70)),
                    const SizedBox(height: 4),
                    Text(rank,
                        style: AppTextStyles.displayMedium
                            .copyWith(color: Colors.white)),
                    Text('Among friends',
                        style: AppTextStyles.bodySmall
                            .copyWith(color: Colors.white70)),
                  ],
                ),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Following',
                        style: AppTextStyles.overline
                            .copyWith(color: Colors.white70)),
                    const SizedBox(height: 4),
                    Text(
                      '${entries.length - 1}',
                      style: AppTextStyles.headingSmall
                          .copyWith(color: Colors.white),
                    ),
                    Text('people',
                        style: AppTextStyles.bodySmall
                            .copyWith(color: Colors.white70)),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ── Following tab ─────────────────────────────────────────────────────────────

class _FollowingTab extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(followingUsersProvider);
    final presence = ref.watch(followingPresenceProvider).valueOrNull ?? const {};

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => ref.refresh(followingUsersProvider.future),
      child: async.when(
        loading: () => ListView(children: const [SkeletonList(count: 8)]),
        error: (e, _) => Center(
          child: Text(friendlyError(e, context: 'social'),
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary)),
        ),
        data: (users) {
          if (users.isEmpty) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.people_outline_rounded,
                      color: AppColors.textMuted, size: 48),
                  SizedBox(height: 12),
                  Text('Not following anyone yet.',
                      style: TextStyle(color: AppColors.textSecondary)),
                  SizedBox(height: 6),
                  Text('Find friends in the Discover tab.',
                      style:
                          TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ],
              ),
            );
          }

          return ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount: users.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (ctx, i) {
              final u = users[i];
              return GestureDetector(
                onTap: () => context.push('/social/user/${u.id}'),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          CircleAvatar(
                            radius: 24,
                            backgroundColor:
                                AppColors.primaryLight.withValues(alpha: 0.2),
                            child: Text(
                              (u.username ?? u.displayName)[0].toUpperCase(),
                              style: AppTextStyles.headingSmall
                                  .copyWith(color: AppColors.primary),
                            ),
                          ),
                          if (presence[u.id] == true)
                            Positioned(
                              bottom: -1,
                              right: -1,
                              child: Container(
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  color: AppColors.success,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: AppColors.surface, width: 2),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          u.username != null ? '@${u.username}' : u.displayName,
                          style: AppTextStyles.labelLarge,
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.local_fire_department_rounded,
                                  color: AppColors.streakFire, size: 16),
                              const SizedBox(width: 3),
                              Text('${u.streak} days',
                                  style: AppTextStyles.labelMedium
                                      .copyWith(color: AppColors.streakFire)),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text('${u.xp} XP',
                              style: AppTextStyles.caption
                                  .copyWith(color: AppColors.primary)),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ── Leaderboard tab ───────────────────────────────────────────────────────────

class _LeaderboardTab extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(leaderboardProvider);

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => ref.refresh(leaderboardProvider.future),
      child: async.when(
        loading: () => ListView(children: const [SkeletonList(count: 8)]),
        error: (e, _) => Center(
          child: Text(friendlyError(e, context: 'social'),
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary)),
        ),
        data: (entries) {
          if (entries.isEmpty) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.emoji_events_outlined,
                      color: AppColors.textMuted, size: 48),
                  SizedBox(height: 12),
                  Text('Follow people to see the leaderboard.',
                      style: TextStyle(color: AppColors.textSecondary)),
                ],
              ),
            );
          }

          final medalColors = [
            AppColors.gold,
            Colors.grey[400]!,
            AppColors.streakFire,
          ];

          return ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount: entries.length,
            itemBuilder: (ctx, i) {
              final e = entries[i];
              final rank = i + 1;

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: e.isMe
                      ? AppColors.primary.withValues(alpha: 0.06)
                      : AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: e.isMe
                      ? Border.all(
                          color: AppColors.primary.withValues(alpha: 0.3))
                      : null,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 32,
                      child: rank <= 3
                          ? Icon(Icons.emoji_events_rounded,
                              color: medalColors[rank - 1], size: 24)
                          : Text('#$rank',
                              style: AppTextStyles.labelLarge
                                  .copyWith(color: AppColors.textSecondary),
                              textAlign: TextAlign.center),
                    ),
                    const SizedBox(width: 12),
                    CircleAvatar(
                      radius: 20,
                      backgroundColor:
                          AppColors.primaryLight.withValues(alpha: 0.15),
                      child: Text(
                        (e.username ?? e.displayName)[0].toUpperCase(),
                        style: AppTextStyles.labelLarge
                            .copyWith(color: AppColors.primary),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.isMe
                                ? 'You'
                                : (e.username != null
                                    ? '@${e.username}'
                                    : e.displayName),
                            style: AppTextStyles.labelLarge.copyWith(
                              color: e.isMe
                                  ? AppColors.primary
                                  : AppColors.textPrimary,
                            ),
                          ),
                          Row(
                            children: [
                              const Icon(Icons.local_fire_department_rounded,
                                  color: AppColors.streakFire, size: 13),
                              const SizedBox(width: 3),
                              Text('${e.streak} day streak',
                                  style: AppTextStyles.caption),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Text('${e.xp} XP',
                        style: AppTextStyles.labelLarge
                            .copyWith(color: AppColors.primary)),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _DiscoverTab extends ConsumerStatefulWidget {
  @override
  ConsumerState<_DiscoverTab> createState() => _DiscoverTabState();
}

class _DiscoverTabState extends ConsumerState<_DiscoverTab> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final suggestState = ref.watch(contactSuggestionsProvider);
    final searchAsync = ref.watch(usernameSearchProvider(_searchQuery));

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        // ── Username search ──────────────────────────────────────────────
        TextField(
          controller: _searchCtrl,
          autocorrect: false,
          decoration: InputDecoration(
            hintText: 'Search by @username',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
          ),
          onChanged: (v) =>
              setState(() => _searchQuery = v.trim().toLowerCase()),
        ),

        // ── Search results ───────────────────────────────────────────────
        if (_searchQuery.isNotEmpty) ...[
          const SizedBox(height: 16),
          searchAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => _ErrorBanner(
                message: friendlyError(e,
                    context: 'user-search', action: 'search for users')),
            data: (results) {
              if (results.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'No user found with that username.',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${results.length} result${results.length == 1 ? '' : 's'}',
                    style: AppTextStyles.labelMedium
                        .copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  ...results.map(
                    (user) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _SuggestedUserCard(user: user),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 8),
        ],

        // ── Find from contacts banner ────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.contacts_rounded,
                        color: AppColors.primary, size: 22),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Find Friends from Contacts',
                            style: AppTextStyles.labelLarge),
                        SizedBox(height: 2),
                        Text(
                          'See which of your contacts are already on ExamSaver.',
                          style: TextStyle(
                              color: AppColors.textSecondary, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _ContactsActionButton(suggestState: suggestState),
            ],
          ),
        ),

        // ── Results ──────────────────────────────────────────────────────
        if (suggestState.loading) ...[
          const SizedBox(height: 24),
          const Center(child: CircularProgressIndicator()),
        ] else if (suggestState.error != null) ...[
          const SizedBox(height: 24),
          _ErrorBanner(message: suggestState.error!),
        ] else if (suggestState.suggestions.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(
            '${suggestState.suggestions.length} friend${suggestState.suggestions.length == 1 ? '' : 's'} found',
            style: AppTextStyles.labelMedium
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 12),
          ...suggestState.suggestions.map(
            (user) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SuggestedUserCard(user: user),
            ),
          ),
        ] else if (suggestState.permission ==
            ContactsPermissionStatus.granted) ...[
          const SizedBox(height: 32),
          Center(
            child: Column(
              children: [
                const Icon(Icons.people_outline_rounded,
                    color: AppColors.textMuted, size: 48),
                const SizedBox(height: 12),
                const Text('None of your contacts are on ExamSaver yet.',
                    style: TextStyle(color: AppColors.textSecondary)),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: () => SharePlus.instance.share(
                    ShareParams(
                      text:
                          'Study smarter with ExamSaver! Turn any document into flashcards, quizzes, and summaries powered by AI. Download it here: https://examsaverapp.com',
                      subject: 'Join me on ExamSaver',
                    ),
                  ),
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: const Text('Invite Friends'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ContactsActionButton extends ConsumerWidget {
  final ContactSuggestionsState suggestState;
  const _ContactsActionButton({required this.suggestState});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (suggestState.permission == ContactsPermissionStatus.permanentlyDenied) {
      return SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: openAppSettings,
          icon: const Icon(Icons.settings_rounded, size: 18),
          label: const Text('Open Settings to Allow Contacts'),
        ),
      );
    }

    final isLoading = suggestState.loading;
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: isLoading
            ? null
            : () =>
                ref.read(contactSuggestionsProvider.notifier).requestAndLoad(),
        icon: isLoading
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.search_rounded, size: 18),
        label: Text(suggestState.permission == ContactsPermissionStatus.granted
            ? 'Refresh'
            : 'Find Friends'),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }
}

class _SuggestedUserCard extends ConsumerWidget {
  final SuggestedUser user;
  const _SuggestedUserCard({required this.user});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inProgress = isFollowingInProgress(user.id, ref);
    final followingIds = ref.watch(followingIdsProvider).valueOrNull ?? {};
    final isFollowing = followingIds.contains(user.id);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: AppColors.primary.withValues(alpha: 0.12),
            child: Text(
              user.displayName[0].toUpperCase(),
              style:
                  AppTextStyles.headingSmall.copyWith(color: AppColors.primary),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(user.displayName, style: AppTextStyles.labelLarge),
                if (user.username != null) ...[
                  const SizedBox(height: 1),
                  Text('@${user.username}',
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textMuted)),
                ],
                const SizedBox(height: 2),
                Row(
                  children: [
                    const Icon(Icons.local_fire_department_rounded,
                        color: AppColors.streakFire, size: 14),
                    const SizedBox(width: 3),
                    Text('${user.streak} day streak',
                        style: AppTextStyles.caption),
                    const SizedBox(width: 10),
                    Text('${user.xp} XP',
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.primary)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 88,
            child: ElevatedButton(
              onPressed: inProgress
                  ? null
                  : () => isFollowing
                      ? unfollowUser(user.id, ref)
                      : followUser(user.id, ref),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    isFollowing ? AppColors.surfaceVariant : AppColors.primary,
                foregroundColor:
                    isFollowing ? AppColors.textSecondary : Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 8),
                textStyle: AppTextStyles.labelMedium,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: inProgress
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: isFollowing
                            ? AppColors.textSecondary
                            : Colors.white,
                      ),
                    )
                  : Text(isFollowing ? 'Unfollow' : 'Follow'),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shared tab ────────────────────────────────────────────────────────────────

class _SharedTab extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inboxAsync = ref.watch(inboxProvider);
    final challengesAsync = ref.watch(pendingChallengesProvider);
    final roomInvitesAsync = ref.watch(pendingRoomInvitesProvider);
    final activeRooms = ref.watch(activeRoomsProvider).valueOrNull ?? const [];

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async {
        await Future.wait([
          ref.refresh(inboxProvider.future),
          ref.refresh(pendingChallengesProvider.future),
          ref.refresh(pendingRoomInvitesProvider.future),
          ref.refresh(activeRoomsProvider.future),
        ]);
      },
      child: inboxAsync.when(
        loading: () => ListView(children: const [SkeletonList(count: 6)]),
        error: (e, _) => Center(
          child: Text(friendlyError(e, context: 'social'),
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary)),
        ),
        data: (items) {
          return challengesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Text(friendlyError(e, context: 'social'),
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary)),
            ),
            data: (challenges) => roomInvitesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Text(friendlyError(e, context: 'social'),
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary)),
              ),
              data: (roomInvites) {
                if (items.isEmpty &&
                    challenges.isEmpty &&
                    roomInvites.isEmpty &&
                    activeRooms.isEmpty) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.share_outlined,
                            color: AppColors.textMuted, size: 48),
                        SizedBox(height: 12),
                        Text('No invites yet.',
                            style: TextStyle(color: AppColors.textSecondary)),
                        SizedBox(height: 6),
                        Text(
                          'Quiz room invites, live challenges, and shared study sets from friends will appear here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (activeRooms.isNotEmpty) ...[
                      const Text('Continue where you left off',
                          style: AppTextStyles.headingSmall),
                      const SizedBox(height: 12),
                      ...activeRooms.map(
                        (room) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: ActiveRoomCard(room: room),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (roomInvites.isNotEmpty) ...[
                      const Text('Quiz Room Invites',
                          style: AppTextStyles.headingSmall),
                      const SizedBox(height: 12),
                      ...roomInvites.map(
                        (invite) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _RoomInviteCard(invite: invite),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (challenges.isNotEmpty) ...[
                      const Text('Live Challenges',
                          style: AppTextStyles.headingSmall),
                      const SizedBox(height: 12),
                      ...challenges.map(
                        (challenge) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _PendingChallengeCard(challenge: challenge),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (items.isNotEmpty) ...[
                      const Text('Shared Sets',
                          style: AppTextStyles.headingSmall),
                      const SizedBox(height: 12),
                      ...items.map(
                        (item) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _SharedItemCard(item: item),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _RoomInviteCard extends ConsumerWidget {
  final QuizRoomInvite invite;

  const _RoomInviteCard({required this.invite});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GestureDetector(
      onTap: () async {
        if (!invite.isRead) {
          await markRoomInviteRead(invite.id, ref);
        }
        if (!context.mounted) return;
        context.push('/room/lobby/${invite.room.code}?join=1');
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: invite.isRead
              ? AppColors.surface
              : AppColors.primary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: invite.isRead
                ? AppColors.border
                : AppColors.primary.withValues(alpha: 0.22),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.groups_rounded,
                color: AppColors.primary,
                size: 22,
              ),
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
                          invite.room.displayTopic,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.labelLarge,
                        ),
                      ),
                      if (!invite.isRead)
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: AppColors.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${invite.inviterName} invited you · ${invite.room.questionCount} questions · ${invite.room.timePerQuestion}s each',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Up to ${invite.room.maxPlayers} players can join',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingChallengeCard extends StatelessWidget {
  final ChallengeSession challenge;

  const _PendingChallengeCard({required this.challenge});

  @override
  Widget build(BuildContext context) {
    final secondsLeft = challenge.secondsUntilExpiry;

    return GestureDetector(
      onTap: () => context.push('/challenge/invite/${challenge.id}'),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.bolt_rounded,
                color: AppColors.warning,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    challenge.displayTopic,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.labelLarge,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${challenge.challengerName ?? 'A friend'} challenged you · ${challenge.questionCount} questions · ${challenge.timePerQuestion}s each',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    secondsLeft == null
                        ? 'Tap to open. Your 4-minute accept window starts then.'
                        : 'Expires in ${_formatSeconds(secondsLeft)}',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.warning,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.textMuted, size: 20),
          ],
        ),
      ),
    );
  }
}

class _SharedItemCard extends ConsumerWidget {
  final SharedSetItem item;
  const _SharedItemCard({required this.item});

  static const _typeIcons = {
    'flashcard': Icons.style_rounded,
    'mcq': Icons.quiz_rounded,
    'fill_blank': Icons.edit_note_rounded,
    'summary': Icons.summarize_rounded,
  };

  static const _typeColors = {
    'flashcard': AppColors.primary,
    'mcq': AppColors.info,
    'fill_blank': AppColors.warning,
    'summary': AppColors.success,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final icon = item.isChallenge
        ? Icons.emoji_events_rounded
        : (_typeIcons[item.setType] ?? Icons.school_rounded);
    final color = item.isChallenge
        ? AppColors.warning
        : (_typeColors[item.setType] ?? AppColors.primary);

    return GestureDetector(
      onTap: () async {
        if (!item.isRead) await markShareRead(item.id, ref);
        if (!context.mounted) return;
        final route = switch (item.setType) {
          'mcq' => '/practice/mcq/${item.studySetId}',
          'fill_blank' => '/practice/fill-blank/${item.studySetId}',
          'summary' => '/practice/summary/${item.studySetId}',
          _ => '/practice/flashcards/${item.studySetId}',
        };
        context.push(
          route,
          extra: GenerateParams(
            materialId: '',
            studySetId: item.studySetId,
            materialTitle: item.materialTitle,
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: item.isRead
              ? AppColors.surface
              : AppColors.primary.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: item.isRead
                ? AppColors.border
                : AppColors.primary.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(item.materialTitle,
                            style: AppTextStyles.labelLarge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                      if (!item.isRead)
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: AppColors.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.isChallenge
                        ? '${item.senderName} challenged you with ${item.typeLabel}'
                        : '${item.typeLabel} from ${item.senderName}',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                  if (item.message != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      '"${item.message}"',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right_rounded,
                color: AppColors.textMuted, size: 20),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;
  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: AppColors.error, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message,
                style:
                    AppTextStyles.bodySmall.copyWith(color: AppColors.error)),
          ),
        ],
      ),
    );
  }
}

String _formatSeconds(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  final minutes = safe ~/ 60;
  final remainder = safe % 60;
  return '$minutes:${remainder.toString().padLeft(2, '0')}';
}
