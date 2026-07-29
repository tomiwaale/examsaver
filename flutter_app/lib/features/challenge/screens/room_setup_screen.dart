import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart' show SharePlus, ShareParams;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../materials/models/material_model.dart';
import '../../materials/providers/materials_provider.dart';
import '../../social/providers/social_provider.dart';
import '../providers/room_invites_provider.dart';
import '../widgets/join_room_sheet.dart';
import '../providers/room_provider.dart';

class RoomSetupScreen extends ConsumerStatefulWidget {
  final String? materialId;
  final String? materialTitle;

  /// When set, the room serves this exact saved quiz — the backend skips the
  /// question bank and Gemini entirely, so friends take the quiz being shared.
  final String? studySetId;
  final String? initialInviteeId;
  final String? initialInviteeName;

  const RoomSetupScreen({
    super.key,
    this.materialId,
    this.materialTitle,
    this.studySetId,
    this.initialInviteeId,
    this.initialInviteeName,
  });

  @override
  ConsumerState<RoomSetupScreen> createState() => _RoomSetupScreenState();
}

class _RoomSetupScreenState extends ConsumerState<RoomSetupScreen> {
  final _topicCtrl = TextEditingController();
  final Map<String, String> _selectedInvitees = {};

  bool _useMaterial = false;
  int _questionCount = 5;
  int _timePerQuestion = 15;
  int _maxPlayers = 4;
  bool _loading = false;
  String? _selectedMaterialId;
  String? _selectedMaterialTitle;

  /// Saved quiz this room is pinned to. Cleared if the host switches to a
  /// different material or a topic — then it's a normal generated room.
  String? _studySetId;

  /// Question count of the pinned quiz. While pinned, the room uses exactly
  /// this many questions (capped at [_roomMaxQuestions]) — challenging a
  /// friend on a quiz means the whole quiz, not a slice of it.
  int? _pinnedQuizSize;

  /// Server-side ceiling on questions per room (see rooms.py validation).
  static const _roomMaxQuestions = 20;

  static const _questionOptions = [3, 5, 10, 15];
  static const _timerOptions = [10, 15, 20, 30];
  static const _maxPlayerOptions = [2, 4, 6, 8, 10, 20];

  @override
  void initState() {
    super.initState();
    _selectedMaterialId = widget.materialId;
    _selectedMaterialTitle = widget.materialTitle;
    _useMaterial = widget.materialId != null;
    _studySetId = widget.studySetId;
    if (_studySetId != null) _fetchPinnedQuizSize();

    final initialInviteeId = widget.initialInviteeId?.trim();
    if (initialInviteeId != null && initialInviteeId.isNotEmpty) {
      _selectedInvitees[initialInviteeId] =
          (widget.initialInviteeName?.trim().isNotEmpty ?? false)
              ? widget.initialInviteeName!.trim()
              : 'Friend';
    }
    _syncMaxPlayersWithSelection();
  }

  @override
  void dispose() {
    _topicCtrl.dispose();
    super.dispose();
  }

  /// Locks the question count to the pinned quiz's size, so the challenge is
  /// the exact quiz the host took. On any failure the pin still works —
  /// the backend caps the count at the set size — we just can't lock the UI.
  Future<void> _fetchPinnedQuizSize() async {
    try {
      final row = await Supabase.instance.client
          .from('study_sets')
          .select('question_count')
          .eq('id', _studySetId!)
          .maybeSingle();
      final size = (row?['question_count'] as num?)?.toInt() ?? 0;
      if (!mounted || size <= 0 || _studySetId == null) return;
      setState(() => _pinnedQuizSize = size);
    } catch (_) {}
  }

  /// The count the room is created with: the pinned quiz's full size when
  /// pinned (capped at the room limit), otherwise the host's chip choice.
  int get _effectiveQuestionCount =>
      _useMaterial && _studySetId != null && _pinnedQuizSize != null
          ? _pinnedQuizSize!.clamp(1, _roomMaxQuestions)
          : _questionCount;

  void _unpinQuiz() {
    _studySetId = null;
    _pinnedQuizSize = null;
  }

  int get _minimumPlayers => (_selectedInvitees.length + 1).clamp(2, 20);

  List<int> get _playerOptions {
    final options = {..._maxPlayerOptions, _minimumPlayers}.toList()..sort();
    return options.where((value) => value >= _minimumPlayers).toList();
  }

  void _syncMaxPlayersWithSelection() {
    if (_maxPlayers < _minimumPlayers) {
      _maxPlayers = _minimumPlayers;
    }
  }

  void _toggleInvitee(SuggestedUser user) {
    setState(() {
      if (_selectedInvitees.containsKey(user.id)) {
        _selectedInvitees.remove(user.id);
      } else {
        _selectedInvitees[user.id] = user.displayName;
      }
      _syncMaxPlayersWithSelection();
    });
  }

  Future<void> _pickMaterial(List<MaterialModel> readyMaterials) async {
    if (readyMaterials.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You need at least one processed material first.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final material = await showModalBottomSheet<MaterialModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _MaterialPickerSheet(materials: readyMaterials),
    );

    if (!mounted || material == null) return;
    setState(() {
      _useMaterial = true;
      // Picking a different material unpins the saved quiz — the room goes
      // back to generated questions for the new material.
      if (material.id != _selectedMaterialId) _unpinQuiz();
      _selectedMaterialId = material.id;
      _selectedMaterialTitle = material.title;
    });
  }

  Future<void> _create() async {
    final topic = _topicCtrl.text.trim();
    if (!_useMaterial && topic.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a topic for the quiz challenge.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_useMaterial &&
        (_selectedMaterialId == null || _selectedMaterialId!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose a processed material for this challenge.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _loading = true);
    try {
      final result = await ref.read(roomProvider.notifier).createRoom(
            topic: _useMaterial ? null : topic,
            materialId: _useMaterial ? _selectedMaterialId : null,
            materialTitle: _useMaterial ? _selectedMaterialTitle : null,
            studySetId: _useMaterial ? _studySetId : null,
            questionCount: _effectiveQuestionCount,
            timePerQuestion: _timePerQuestion,
            maxPlayers: _maxPlayers,
          );

      if (_selectedInvitees.isNotEmpty) {
        await createRoomInvites(
          roomCode: result['code']!,
          inviteeIds: _selectedInvitees.keys,
        );
      }

      if (!mounted) return;

      final code = result['code']!;
      // Rebuild the link on the app's own domain from the share token (the
      // last path segment of whatever the backend returned) so it's correct
      // even before the backend is redeployed.
      final shareToken = Uri.parse(result['share_url']!).pathSegments.last;
      final shareUrl = AppConstants.roomShareUrl(shareToken);
      final inviteCount = _selectedInvitees.length;
      final challengeTarget = _useMaterial
          ? (_selectedMaterialTitle ?? 'my processed material')
          : topic;

      await SharePlus.instance.share(
        ShareParams(
          text: inviteCount == 0
              ? 'Join my ExamSaver challenge on "$challengeTarget". Code: $code\n$shareUrl'
              : 'I just opened a ExamSaver challenge room on "$challengeTarget". Code: $code\n$shareUrl',
          subject: 'ExamSaver Quiz Challenge',
        ),
      );

      if (mounted) {
        context.push('/room/lobby/$code');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e,
              context: 'create-room', action: 'create the room')),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final materialsAsync = ref.watch(materialsProvider);
    final followingAsync = ref.watch(followingUsersProvider);

    final readyMaterials = materialsAsync.valueOrNull
            ?.where((material) => material.isReady)
            .toList() ??
        const <MaterialModel>[];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Challenge Friends'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          TextButton.icon(
            onPressed: () => showJoinRoomSheet(context),
            icon: const Icon(Icons.login_rounded, color: Colors.white, size: 18),
            label: const Text('Join by code',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.groups_rounded,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Challenge one friend or turn it into a group quiz.',
                          style: AppTextStyles.bodyMedium.copyWith(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Pick any topic or a processed material, invite followers, then share the room link if you want more people in.',
                          style: AppTextStyles.bodySmall.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const _SectionLabel('Quiz source'),
            const SizedBox(height: 8),
            _ToggleRow(
              left: 'Any topic',
              right: 'Processed material',
              usedRight: _useMaterial,
              onToggle: (useMaterial) async {
                if (useMaterial && readyMaterials.isEmpty) {
                  await _pickMaterial(readyMaterials);
                  return;
                }
                setState(() => _useMaterial = useMaterial);
              },
            ),
            const SizedBox(height: 18),
            if (!_useMaterial) ...[
              const _SectionLabel('Topic'),
              const SizedBox(height: 8),
              TextField(
                controller: _topicCtrl,
                decoration: const InputDecoration(
                  hintText:
                      'e.g. Human Anatomy, World War II, Python basics...',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.lightbulb_outline_rounded),
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
            ] else ...[
              const _SectionLabel('Material'),
              const SizedBox(height: 8),
              _MaterialSourceCard(
                title: _selectedMaterialTitle,
                readyCount: readyMaterials.length,
                onChoose: () => _pickMaterial(readyMaterials),
              ),
              if (_studySetId != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.push_pin_rounded,
                        size: 14, color: AppColors.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Friends will get the exact questions from your saved quiz.',
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ],
            ],
            const SizedBox(height: 28),
            const _SectionLabel('Challenge settings'),
            const SizedBox(height: 8),
            _SettingCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _MiniLabel('Number of questions'),
                  const SizedBox(height: 10),
                  // Pinned to a saved quiz: the challenge is the exact quiz
                  // the host took, so the count isn't a choice — it's the
                  // quiz's own size (capped at the room limit).
                  if (_useMaterial && _pinnedQuizSize != null)
                    Row(
                      children: [
                        const Icon(Icons.lock_rounded,
                            size: 14, color: AppColors.primary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _pinnedQuizSize! > _roomMaxQuestions
                                ? 'First $_roomMaxQuestions of your '
                                    '$_pinnedQuizSize questions (room limit)'
                                : 'All $_effectiveQuestionCount questions from your quiz',
                            style: AppTextStyles.bodySmall
                                .copyWith(color: AppColors.textPrimary),
                          ),
                        ),
                      ],
                    )
                  else
                    _ChipRow(
                      options: _questionOptions,
                      selected: _questionCount,
                      onSelect: (value) =>
                          setState(() => _questionCount = value),
                      label: (value) => '$value',
                    ),
                  const SizedBox(height: 18),
                  const _MiniLabel('Time per question'),
                  const SizedBox(height: 10),
                  _ChipRow(
                    options: _timerOptions,
                    selected: _timePerQuestion,
                    onSelect: (value) =>
                        setState(() => _timePerQuestion = value),
                    label: (value) => '${value}s',
                  ),
                  const SizedBox(height: 18),
                  const _MiniLabel('How many players can join?'),
                  const SizedBox(height: 10),
                  _ChipRow(
                    options: _playerOptions,
                    selected: _maxPlayers,
                    onSelect: (value) => setState(() => _maxPlayers = value),
                    label: (value) => '$value',
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _selectedInvitees.isEmpty
                        ? 'Leave extra spots if you want to share the room link after creating it.'
                        : 'You already picked ${_selectedInvitees.length} friend${_selectedInvitees.length == 1 ? '' : 's'}, so the room keeps enough spots for everyone.',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const _SectionLabel('Invite followers'),
            const SizedBox(height: 8),
            Text(
              'Select one or more people now. They can open the invite from the app and jump straight into the room.',
              style: AppTextStyles.bodySmall.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            if (_selectedInvitees.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _selectedInvitees.entries)
                    _SelectedInviteeChip(
                      name: entry.value,
                      onRemove: () {
                        setState(() {
                          _selectedInvitees.remove(entry.key);
                          _syncMaxPlayersWithSelection();
                        });
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            followingAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, _) => _InfoBanner(
                icon: Icons.error_outline_rounded,
                color: AppColors.error,
                message: 'Could not load followers: $error',
              ),
              data: (users) {
                if (users.isEmpty) {
                  return const _InfoBanner(
                    icon: Icons.people_outline_rounded,
                    color: AppColors.textMuted,
                    message:
                        'Follow people first so you can challenge them directly from here.',
                  );
                }

                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final user in users)
                      _InviteeTile(
                        user: user,
                        selected: _selectedInvitees.containsKey(user.id),
                        onTap: () => _toggleInvitee(user),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 32),
            ExamSaverButton(
              label: _selectedInvitees.isEmpty
                  ? 'Create Challenge Room'
                  : 'Create Room & Invite Friends',
              icon: Icons.rocket_launch_rounded,
              loading: _loading,
              onTap: _loading ? null : _create,
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: AppTextStyles.bodyMedium.copyWith(fontWeight: FontWeight.w700),
      );
}

class _MiniLabel extends StatelessWidget {
  final String text;

  const _MiniLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: AppTextStyles.bodySmall.copyWith(
          color: AppColors.textSecondary,
          fontWeight: FontWeight.w700,
        ),
      );
}

class _SettingCard extends StatelessWidget {
  final Widget child;

  const _SettingCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

class _MaterialSourceCard extends StatelessWidget {
  final String? title;
  final int readyCount;
  final VoidCallback onChoose;

  const _MaterialSourceCard({
    required this.title,
    required this.readyCount,
    required this.onChoose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.description_outlined,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title ?? 'Choose a processed material',
                  style: AppTextStyles.bodyMedium.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  readyCount == 0
                      ? 'No ready materials yet'
                      : '$readyCount processed material${readyCount == 1 ? '' : 's'} available',
                  style: AppTextStyles.bodySmall.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onChoose,
            child: Text(title == null ? 'Choose' : 'Change'),
          ),
        ],
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String message;

  const _InfoBanner({
    required this.icon,
    required this.color,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: AppTextStyles.bodySmall.copyWith(
                color: color == AppColors.textMuted
                    ? AppColors.textSecondary
                    : color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  final String left;
  final String right;
  final bool usedRight;
  final ValueChanged<bool> onToggle;

  const _ToggleRow({
    required this.left,
    required this.right,
    required this.usedRight,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _tab(left, !usedRight, () => onToggle(false)),
        const SizedBox(width: 8),
        _tab(right, usedRight, () => onToggle(true)),
      ],
    );
  }

  Widget _tab(String label, bool selected, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : AppColors.surfaceVariant,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Center(
            child: Text(
              label,
              style: AppTextStyles.bodySmall.copyWith(
                color: selected ? Colors.white : AppColors.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChipRow extends StatelessWidget {
  final List<int> options;
  final int selected;
  final ValueChanged<int> onSelect;
  final String Function(int) label;

  const _ChipRow({
    required this.options,
    required this.selected,
    required this.onSelect,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final option in options)
          _SettingChip(
            label: label(option),
            selected: selected == option,
            onTap: () => onSelect(option),
          ),
      ],
    );
  }
}

class _SettingChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SettingChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: AppTextStyles.bodySmall.copyWith(
            color: selected ? Colors.white : AppColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _InviteeTile extends StatelessWidget {
  final SuggestedUser user;
  final bool selected;
  final VoidCallback onTap;

  const _InviteeTile({
    required this.user,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 156,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.08)
              : AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: selected
                      ? AppColors.primary
                      : AppColors.primary.withValues(alpha: 0.12),
                  child: Text(
                    user.displayName[0].toUpperCase(),
                    style: AppTextStyles.bodySmall.copyWith(
                      color: selected ? Colors.white : AppColors.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const Spacer(),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.add_circle_outline_rounded,
                  color: selected ? AppColors.primary : AppColors.textMuted,
                  size: 20,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              user.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodyMedium.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${user.streak} day streak · ${user.xp} XP',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodySmall.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectedInviteeChip extends StatelessWidget {
  final String name;
  final VoidCallback onRemove;

  const _SelectedInviteeChip({
    required this.name,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            name,
            style: AppTextStyles.bodySmall.copyWith(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onRemove,
            child: const Icon(
              Icons.close_rounded,
              size: 16,
              color: AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _MaterialPickerSheet extends StatelessWidget {
  final List<MaterialModel> materials;

  const _MaterialPickerSheet({required this.materials});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Choose processed material',
              style: AppTextStyles.headingMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${materials.length} ready material${materials.length == 1 ? '' : 's'}',
              style: AppTextStyles.bodySmall.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 18),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.6,
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: materials.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, index) {
                  final material = materials[index];
                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.of(context).pop(material),
                      child: Ink(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color:
                                    AppColors.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.article_outlined,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                material.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.bodyMedium.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: AppColors.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
