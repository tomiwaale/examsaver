import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart' show SharePlus, ShareParams;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../models/quiz_room_models.dart';
import '../providers/room_invites_provider.dart';
import '../providers/room_provider.dart';

class RoomLobbyScreen extends ConsumerStatefulWidget {
  final String code;
  final bool autoJoin;

  const RoomLobbyScreen({
    super.key,
    required this.code,
    this.autoJoin = false,
  });

  @override
  ConsumerState<RoomLobbyScreen> createState() => _RoomLobbyScreenState();
}

class _RoomLobbyScreenState extends ConsumerState<RoomLobbyScreen> {
  bool _starting = false;

  String get _myUserId => Supabase.instance.client.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final notifier = ref.read(roomProvider.notifier);
      if (widget.autoJoin) {
        try {
          await notifier.joinRoom(widget.code);
        } catch (_) {
          // If the caller was already in the room, loading below will recover.
        }
      }
      await notifier.loadRoom(widget.code);
    });
  }

  @override
  void dispose() {
    ref.read(roomProvider.notifier).unsubscribe();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _starting = true);
    try {
      await ref.read(roomProvider.notifier).startRoom(widget.code);
      // Navigation happens via Realtime listener below
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e,
                context: 'start-room', action: 'start the room')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _confirmCancel(String code) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this room?'),
        content: const Text(
          "The room will close and anyone you invited won't be able to join. "
          "This can't be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep room'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Cancel room',
                style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(roomProvider.notifier).cancelRoom(code);
      ref.invalidate(activeRoomsProvider);
      if (mounted) context.go('/social');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'cancel-room', action: 'cancel the room')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  void _share(String code, String shareUrl) {
    SharePlus.instance.share(
      ShareParams(
        text: 'Join my ExamSaver room! Code: $code\n$shareUrl',
        subject: 'ExamSaver Quiz Challenge',
      ),
    );
  }

  Future<void> _copyCode(String code) async {
    // The write has to be awaited: on web Clipboard.setData goes out to
    // navigator.clipboard.writeText, which rejects when the page lacks
    // clipboard permission or a secure context. Fire-and-forget swallowed
    // that rejection and reported success onto an empty clipboard.
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Room code copied!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not copy the code — select it and copy manually.\nCode: $code'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Navigate to live screen when room goes active
    ref.listen<RoomState>(roomProvider, (_, next) {
      if (next.room?.status == 'active' && mounted) {
        context.go('/room/live/${widget.code}');
      }
    });

    final state = ref.watch(roomProvider);
    final room = state.room;

    if (state.loading && room == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (room == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Lobby')),
        body: Center(
          child: Text(state.error ?? 'Room not found',
              style: AppTextStyles.bodyMedium),
        ),
      );
    }

    final shareUrl = AppConstants.roomShareUrl(room.shareToken);
    final players = state.sortedPlayers;
    final isHost = room.hostId == _myUserId;

    return Scaffold(
      backgroundColor: AppColors.primary,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Waiting for players…'),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_rounded),
            onPressed: () => _share(room.code, shareUrl),
            tooltip: 'Share room',
          ),
          if (isHost)
            IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () => _confirmCancel(room.code),
              tooltip: 'Cancel room',
            ),
        ],
      ),
      body: Column(
        children: [
          // Room code banner
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: GestureDetector(
              onTap: () => _copyCode(room.code),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 20),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    Text(
                      room.code,
                      style: AppTextStyles.displayMedium.copyWith(
                        color: Colors.white,
                        fontSize: 36,
                        letterSpacing: 6,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.copy_rounded,
                            size: 14, color: Colors.white70),
                        const SizedBox(width: 4),
                        Text(
                          'Tap to copy',
                          style: AppTextStyles.bodySmall
                              .copyWith(color: Colors.white70),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Player list
          Expanded(
            child: Container(
              decoration: const BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
                    child: Row(
                      children: [
                        Text(
                          '${players.length} joined',
                          style: AppTextStyles.bodyMedium
                              .copyWith(fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        Text(
                          '${room.questionCount} Qs · ${room.timePerQuestion}s each',
                          style: AppTextStyles.bodySmall.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: players.isEmpty
                        ? Center(
                            child: Text(
                              'Waiting for friends to join…',
                              style: AppTextStyles.bodyMedium.copyWith(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                            itemCount: players.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, i) => _PlayerTile(
                                player: players[i],
                                isHost: players[i].userId == room.hostId),
                          ),
                  ),

                  // Start button (host only) or waiting message
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                    child: isHost
                        ? ExamSaverButton(
                            label: _starting
                                ? 'Generating questions…'
                                : 'Start Game',
                            icon: Icons.play_arrow_rounded,
                            loading: _starting,
                            onTap: players.isEmpty || _starting ? null : _start,
                          )
                        : Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceVariant,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Waiting for host to start…',
                                  style: AppTextStyles.bodyMedium.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerTile extends StatelessWidget {
  final QuizRoomPlayer player;
  final bool isHost;

  const _PlayerTile({required this.player, required this.isHost});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: AppColors.primary.withValues(alpha: 0.12),
            backgroundImage: player.avatarUrl != null
                ? NetworkImage(player.avatarUrl!)
                : null,
            child: player.avatarUrl == null
                ? Text(
                    player.displayName.isNotEmpty
                        ? player.displayName[0].toUpperCase()
                        : '?',
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              player.displayName,
              style: AppTextStyles.bodyMedium.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (player.isGuest)
            const _Badge('Guest', AppColors.warning)
          else if (isHost)
            const _Badge('Host', AppColors.primary),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color color;

  const _Badge(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: AppTextStyles.bodySmall.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
