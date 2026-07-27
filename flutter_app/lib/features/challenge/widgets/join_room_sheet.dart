import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../providers/room_provider.dart';

/// Opens the sheet where a user types a room code to join an existing quiz
/// room. This is the counterpart to sharing a code: the recipient of a
/// "Code: ABC123" message needs somewhere to enter it.
Future<void> showJoinRoomSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _JoinRoomSheet(),
  );
}

class _JoinRoomSheet extends ConsumerStatefulWidget {
  const _JoinRoomSheet();

  @override
  ConsumerState<_JoinRoomSheet> createState() => _JoinRoomSheetState();
}

class _JoinRoomSheetState extends ConsumerState<_JoinRoomSheet> {
  final _controller = TextEditingController();
  bool _joining = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Room codes look like `QUIZ-KESQ`. Be forgiving: accept the full code with
  /// or without the hyphen, or just the 4-character suffix, and normalise to
  /// the canonical `QUIZ-XXXX` form the backend expects.
  String _normalizeCode(String raw) {
    final cleaned = raw.toUpperCase().replaceAll(RegExp(r'\s'), '');
    if (cleaned.isEmpty) return '';
    final suffix = cleaned.replaceFirst(RegExp(r'^QUIZ-?'), '');
    return 'QUIZ-$suffix';
  }

  Future<void> _join() async {
    final code = _normalizeCode(_controller.text);
    if (code == 'QUIZ-') {
      setState(() => _error = 'Enter a room code to join.');
      return;
    }
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      await ref.read(roomProvider.notifier).joinRoom(code);
      if (!mounted) return;
      Navigator.of(context).pop();
      // Already joined above, so no autoJoin — the lobby just loads the room.
      context.push('/room/lobby/$code');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _joining = false;
        _error =
            friendlyError(e, context: 'join-room', action: 'join the room');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 12, 24, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text('Join a quiz room', style: AppTextStyles.headingMedium),
          const SizedBox(height: 6),
          Text(
            'Enter the room code a friend shared with you.',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _controller,
            autofocus: true,
            enabled: !_joining,
            textAlign: TextAlign.center,
            textCapitalization: TextCapitalization.characters,
            style: AppTextStyles.headingMedium.copyWith(letterSpacing: 4),
            inputFormatters: [
              _UpperCaseFormatter(),
              LengthLimitingTextInputFormatter(9),
            ],
            decoration: InputDecoration(
              hintText: 'QUIZ-XXXX',
              prefixIcon: const Icon(Icons.tag_rounded,
                  color: AppColors.primary, size: 20),
              filled: true,
              fillColor: AppColors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
            onSubmitted: (_) => _join(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style:
                  AppTextStyles.bodySmall.copyWith(color: AppColors.error),
            ),
          ],
          const SizedBox(height: 18),
          ExamSaverButton(
            label: 'Join Room',
            icon: Icons.login_rounded,
            loading: _joining,
            onTap: _joining ? null : _join,
          ),
        ],
      ),
    );
  }
}

/// Forces room-code input to uppercase as the user types.
class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(text: newValue.text.toUpperCase());
  }
}
