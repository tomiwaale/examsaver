import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/skeleton.dart';
import '../../challenge/models/challenge_models.dart';
import '../../challenge/models/quiz_room_models.dart';
import '../../challenge/providers/challenge_provider.dart';
import '../../challenge/providers/room_invites_provider.dart';
import '../../challenge/widgets/active_challenge_card.dart';
import '../../challenge/widgets/active_room_card.dart';
import '../../practice/providers/study_set_provider.dart';
import '../providers/share_provider.dart';
import '../providers/social_provider.dart';
import '../../competitions/screens/competitions_screen.dart';
import '../../messages/models/message_models.dart';
import '../../messages/providers/messages_provider.dart';
import '../../messages/utils/open_chat.dart';
import '../../referrals/providers/referral_provider.dart';

class SocialScreen extends ConsumerStatefulWidget {
  const SocialScreen({super.key});

  @override
  ConsumerState<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends ConsumerState<SocialScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  int _index = SocialTabs.friends;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _tabs.addListener(_onTabChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The query parameter wins: it arrived with this navigation, so it can
      // only ever mean this instance. The provider is the fallback for the
      // in-screen switches that have no navigation to ride on.
      final requested = GoRouterState.of(context).uri.queryParameters['tab'];
      final tab = SocialTabs.byName[requested] ?? ref.read(socialOpenTabProvider);
      if (tab != null) {
        _tabs.animateTo(tab);
        ref.read(socialOpenTabProvider.notifier).state = null;
      }
    });
  }

  /// The rank strip only describes the friends list, so rebuild on tab change
  /// to collapse it away on the other tabs.
  void _onTabChanged() {
    if (_tabs.index != _index) setState(() => _index = _tabs.index);
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  /// Shares the user's referral code when we have it, so the invite is
  /// attributed and can earn them premium days. Falls back to the plain link
  /// while the code is still loading or failed to load — an invite that earns
  /// nothing still beats a share sheet that doesn't open.
  void _shareInvite(BuildContext context) {
    final summary = ref.read(referralSummaryProvider).valueOrNull;

    SharePlus.instance.share(
      ShareParams(
        text: summary != null && summary.code.isNotEmpty
            ? summary.shareMessage
            : 'Study smarter with ExamSaver! Turn any document into flashcards, quizzes, and summaries powered by AI. Download it here: https://examsaverapp.com',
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
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Social', style: AppTextStyles.headingLarge),
                  Row(
                    children: [
                      const _MessagesButton(),
                      IconButton(
                        icon: const Icon(Icons.person_add_rounded,
                            color: AppColors.primary),
                        tooltip: 'Invite friends',
                        onPressed: () => _shareInvite(context),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: _index == SocialTabs.friends
                  ? const _RankStrip()
                  : const SizedBox(width: double.infinity),
            ),
            TabBar(
              controller: _tabs,
              labelColor: AppColors.primary,
              unselectedLabelColor: AppColors.textMuted,
              indicatorColor: AppColors.primary,
              indicatorSize: TabBarIndicatorSize.tab,
              labelStyle: AppTextStyles.labelLarge,
              labelPadding: EdgeInsets.zero,
              tabs: [
                const Tab(text: 'Friends'),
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
                  _FriendsTab(),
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

/// Opens the chat list, with a badge for unread messages.
class _MessagesButton extends ConsumerWidget {
  const _MessagesButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadMessageCountProvider).valueOrNull ?? 0;

    return IconButton(
      tooltip: 'Messages',
      onPressed: () => context.push(AppRoutes.messages),
      icon: unread == 0
          ? const Icon(Icons.chat_bubble_outline_rounded,
              color: AppColors.primary)
          : Badge.count(
              count: unread,
              child: const Icon(Icons.chat_bubble_outline_rounded,
                  color: AppColors.primary),
            ),
    );
  }
}

// ── Rank strip ───────────────────────────────────────────────────────────────

/// Compact three-stat header for the friends list. Deliberately one row tall so
/// the list itself gets the screen instead of the header.
class _RankStrip extends ConsumerWidget {
  const _RankStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(leaderboardProvider).valueOrNull;
    final myIndex = entries?.indexWhere((e) => e.isMe) ?? -1;
    final me = myIndex == -1 ? null : entries![myIndex];
    final following =
        entries == null || entries.isEmpty ? 0 : entries.length - 1;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          gradient: AppColors.primaryGradient,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            _RankStat(
                value: myIndex == -1 ? '—' : '#${myIndex + 1}',
                label: 'Your rank'),
            const _StripDivider(),
            _RankStat(value: '${me?.xp ?? 0}', label: 'Total XP'),
            const _StripDivider(),
            _RankStat(value: '$following', label: 'Following'),
          ],
        ),
      ),
    );
  }
}

class _RankStat extends StatelessWidget {
  final String value;
  final String label;
  const _RankStat({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(value,
              style: AppTextStyles.headingSmall.copyWith(color: Colors.white)),
          const SizedBox(height: 2),
          Text(label,
              style: AppTextStyles.overline.copyWith(color: Colors.white70)),
        ],
      ),
    );
  }
}

class _StripDivider extends StatelessWidget {
  const _StripDivider();

  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 30,
        color: Colors.white.withValues(alpha: 0.22),
      );
}

// ── Friends tab ──────────────────────────────────────────────────────────────

/// The people you follow, ranked by XP with your own row in place — this used
/// to be two tabs ("Following" and "Leaderboard") over the same data.
class _FriendsTab extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(leaderboardProvider);
    final presence =
        ref.watch(followingPresenceProvider).valueOrNull ?? const {};

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => ref.refresh(leaderboardProvider.future),
      child: async.when(
        loading: () => ListView(children: const [SkeletonList(count: 8)]),
        error: (e, _) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
          children: [
            Text(friendlyError(e, context: 'social'),
                textAlign: TextAlign.center,
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary)),
          ],
        ),
        data: (entries) {
          if (entries.where((e) => !e.isMe).isEmpty) {
            return _EmptyState(
              icon: Icons.people_outline_rounded,
              title: 'No friends yet',
              subtitle: 'Follow people to compare streaks and XP with them.',
              actionLabel: 'Find friends',
              onAction: () => ref.read(socialOpenTabProvider.notifier).state =
                  SocialTabs.discover,
            );
          }

          return ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            itemCount: entries.length,
            separatorBuilder: (_, __) => Container(
              color: AppColors.surface,
              child: const Padding(
                padding: EdgeInsets.only(left: 60),
                child:
                    Divider(height: 1, thickness: 1, color: AppColors.divider),
              ),
            ),
            itemBuilder: (ctx, i) => _FriendRow(
              entry: entries[i],
              rank: i + 1,
              isOnline: presence[entries[i].id] == true,
              isFirst: i == 0,
              isLast: i == entries.length - 1,
            ),
          );
        },
      ),
    );
  }
}

/// One row of the friends list. Rows sit flush against each other inside a
/// single rounded group instead of each being its own floating card.
class _FriendRow extends StatelessWidget {
  final LeaderboardEntry entry;
  final int rank;
  final bool isOnline;
  final bool isFirst;
  final bool isLast;

  const _FriendRow({
    required this.entry,
    required this.rank,
    required this.isOnline,
    required this.isFirst,
    required this.isLast,
  });

  static const _medalColors = [
    AppColors.gold,
    Color(0xFFB0BEC5),
    AppColors.streakFire,
  ];

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.vertical(
      top: Radius.circular(isFirst ? 16 : 0),
      bottom: Radius.circular(isLast ? 16 : 0),
    );
    final name = entry.isMe
        ? 'You'
        : (entry.username != null ? '@${entry.username}' : entry.displayName);

    return Material(
      color: entry.isMe
          ? AppColors.primary.withValues(alpha: 0.06)
          : AppColors.surface,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap:
            entry.isMe ? null : () => context.push('/social/user/${entry.id}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: rank <= 3
                    ? Icon(Icons.emoji_events_rounded,
                        color: _medalColors[rank - 1], size: 20)
                    : Text('$rank',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.labelMedium
                            .copyWith(color: AppColors.textMuted)),
              ),
              const SizedBox(width: 8),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  _Avatar(
                    radius: 18,
                    url: entry.avatarUrl,
                    name: entry.username ?? entry.displayName,
                  ),
                  if (isOnline)
                    Positioned(
                      bottom: -1,
                      right: -1,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: AppColors.success,
                          shape: BoxShape.circle,
                          border:
                              Border.all(color: AppColors.surface, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelLarge.copyWith(
                        color: entry.isMe
                            ? AppColors.primary
                            : AppColors.textPrimary,
                      ),
                    ),
                    // Zero-streak rows stay quiet — repeating "0 days" on every
                    // row is noise, not information.
                    if (entry.streak > 0) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          const Icon(Icons.local_fire_department_rounded,
                              color: AppColors.streakFire, size: 13),
                          const SizedBox(width: 3),
                          Text(formatStreak(entry.streak),
                              style: AppTextStyles.caption
                                  .copyWith(color: AppColors.streakFire)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text('${entry.xp} XP',
                  style:
                      AppTextStyles.labelLarge.copyWith(color: AppColors.primary)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Scrollable empty state — keeps pull-to-refresh alive and can offer a way out.
class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(32, 72, 32, 32),
      children: [
        Icon(icon, color: AppColors.textMuted, size: 44),
        const SizedBox(height: 14),
        Text(title,
            textAlign: TextAlign.center, style: AppTextStyles.headingSmall),
        const SizedBox(height: 6),
        Text(subtitle,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary)),
        if (actionLabel != null) ...[
          const SizedBox(height: 20),
          Center(
            child: ElevatedButton(
              onPressed: onAction,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              ),
              child: Text(actionLabel!),
            ),
          ),
        ],
      ],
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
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

        const SizedBox(height: 16),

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
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          _Avatar(radius: 20, url: user.avatarUrl, name: user.displayName),
          const SizedBox(width: 12),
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
                    if (user.streak > 0) ...[
                      const Icon(Icons.local_fire_department_rounded,
                          color: AppColors.streakFire, size: 13),
                      const SizedBox(width: 3),
                      Text(formatStreak(user.streak),
                          style: AppTextStyles.caption
                              .copyWith(color: AppColors.streakFire)),
                      const SizedBox(width: 10),
                    ],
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

class _SharedTab extends ConsumerStatefulWidget {
  @override
  ConsumerState<_SharedTab> createState() => _SharedTabState();
}

class _SharedTabState extends ConsumerState<_SharedTab> {
  @override
  void initState() {
    super.initState();
    // Opening the inbox acknowledges pending followers: the cards stay, but
    // they stop counting toward the badge.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) markFollowersSeen(ref);
    });
  }

  @override
  Widget build(BuildContext context) {
    final inboxAsync = ref.watch(inboxProvider);
    final challengesAsync = ref.watch(pendingChallengesProvider);
    final roomInvitesAsync = ref.watch(pendingRoomInvitesProvider);
    final activeRooms = ref.watch(activeRoomsProvider).valueOrNull ?? const [];
    final activeChallenges =
        ref.watch(activeChallengesProvider).valueOrNull ?? const [];

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async {
        await Future.wait([
          ref.refresh(inboxProvider.future),
          ref.refresh(pendingChallengesProvider.future),
          ref.refresh(pendingRoomInvitesProvider.future),
          ref.refresh(activeRoomsProvider.future),
          ref.refresh(activeChallengesProvider.future),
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
                final followers =
                    ref.watch(newFollowersProvider).valueOrNull ?? const [];

                if (items.isEmpty &&
                    challenges.isEmpty &&
                    roomInvites.isEmpty &&
                    activeRooms.isEmpty &&
                    activeChallenges.isEmpty &&
                    followers.isEmpty) {
                  return const _EmptyState(
                    icon: Icons.inbox_rounded,
                    title: 'No invites yet',
                    subtitle:
                        'Quiz room invites, live challenges, and study sets shared by friends land here.',
                  );
                }

                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (followers.isNotEmpty) ...[
                      const Text('New Followers',
                          style: AppTextStyles.headingSmall),
                      const SizedBox(height: 12),
                      ...followers.map(
                        (f) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _FollowerCard(follower: f),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (activeRooms.isNotEmpty ||
                        activeChallenges.isNotEmpty) ...[
                      const Text('Continue where you left off',
                          style: AppTextStyles.headingSmall),
                      const SizedBox(height: 12),
                      // Challenges first: a live match runs on a timer that is
                      // already counting down.
                      ...activeChallenges.map(
                        (challenge) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: ActiveChallengeCard(challenge: challenge),
                        ),
                      ),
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

/// "X started following you", with a one-tap follow back. Once you follow
/// back, the pair is mutual and a Message action replaces the button.
class _FollowerCard extends ConsumerWidget {
  final FollowerNotification follower;
  const _FollowerCard({required this.follower});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followingIds = ref.watch(followingIdsProvider).valueOrNull ?? {};
    final iFollowBack = followingIds.contains(follower.userId);
    final inProgress = isFollowingInProgress(follower.userId, ref);

    return GestureDetector(
      onTap: () => context.push('/social/user/${follower.userId}'),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: follower.seen
              ? AppColors.surface
              : AppColors.primary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: follower.seen
                ? AppColors.border
                : AppColors.primary.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          children: [
            _Avatar(
                radius: 20,
                url: follower.avatarUrl,
                name: follower.handle.replaceFirst('@', '')),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(follower.handle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelLarge),
                  const SizedBox(height: 2),
                  Text(
                    'started following you · ${formatMessageTime(follower.createdAt)}',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (iFollowBack)
              // Mutual now, so messaging is unlocked.
              IconButton(
                tooltip: 'Message',
                icon: const Icon(Icons.chat_bubble_outline_rounded,
                    color: AppColors.primary),
                onPressed: () => openChatWithUser(context, ref, follower.userId,
                    title: follower.handle),
              )
            else
              SizedBox(
                width: 104,
                child: ElevatedButton(
                  onPressed: inProgress
                      ? null
                      : () => followUser(follower.userId, ref),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    textStyle: AppTextStyles.labelMedium,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: inProgress
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Follow back'),
                ),
              ),
          ],
        ),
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

/// Profile photo with a letter fallback, so rows aren't a column of identical
/// initials when people have set a picture.
class _Avatar extends StatelessWidget {
  final double radius;
  final String? url;
  final String name;

  const _Avatar({required this.radius, required this.url, required this.name});

  @override
  Widget build(BuildContext context) {
    final hasPhoto = url != null && url!.isNotEmpty;
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.primaryLight.withValues(alpha: 0.18),
      backgroundImage: hasPhoto ? NetworkImage(url!) : null,
      child: hasPhoto
          ? null
          : Text(
              name.isEmpty ? '?' : name[0].toUpperCase(),
              style:
                  AppTextStyles.labelLarge.copyWith(color: AppColors.primary),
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
