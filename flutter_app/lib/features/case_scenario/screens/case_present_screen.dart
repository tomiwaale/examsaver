/// Presenting the case, then the viva.
///
/// One screen for both because they are one conversation: the student
/// summarises, the consultant reacts and asks, and it runs until the plan is
/// exhausted. Splitting them would make the handover feel like a submission.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../models/case_models.dart';
import '../providers/case_provider.dart';
import '../services/case_voice.dart';
import '../widgets/case_turn_bubble.dart';

class CasePresentScreen extends ConsumerStatefulWidget {
  final String sessionId;
  const CasePresentScreen({super.key, required this.sessionId});

  @override
  ConsumerState<CasePresentScreen> createState() => _CasePresentScreenState();
}

class _CasePresentScreenState extends ConsumerState<CasePresentScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _voice = CaseVoice();
  bool _presented = false;
  bool _connecting = false;

  @override
  void dispose() {
    _voice.dispose();
    // The consultant stays in the room otherwise, and audio keeps being billed.
    unawaited(ref.read(caseSessionProvider.notifier).stopFollowing());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Hand the microphone to the consultant.
  ///
  /// The viva is its own LiveKit room, not the clerking one: a room dispatches
  /// its agent once, at creation, so rejoining the room the patient was in
  /// would seat the student opposite nobody.
  ///
  /// Turns arrive over Postgres Changes while the call is live, because the
  /// worker writes them from its own process — so the feed starts BEFORE the
  /// room, or the consultant's first question lands before anything is
  /// listening for it.
  Future<void> _goLive() async {
    setState(() => _connecting = true);
    try {
      ref.read(caseSessionProvider.notifier).followTurns(widget.sessionId);
      final grant = await fetchVoiceGrant(widget.sessionId, act: 'viva');
      await _voice.connect(url: grant.url, token: grant.token);
      if (!mounted) return;

      if (_voice.state.value == VoiceState.micDenied) {
        _snack('ExamSaver needs the microphone to be examined by voice. '
            'You can still type.');
      } else if (_voice.state.value == VoiceState.failed) {
        _snack('Could not connect the call. You can still type.');
      }
    } on VoiceUnavailableException {
      if (mounted) _snack('Voice is not switched on yet — type for now.');
    } catch (e) {
      if (mounted) {
        _snack(friendlyError(e, context: 'cases', action: 'start the call'));
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    _scrollToEnd();

    final notifier = ref.read(caseSessionProvider.notifier);
    try {
      final viva = _presented
          ? await notifier.answerViva(text)
          : await notifier.present(text);
      if (!mounted) return;
      setState(() => _presented = true);
      _scrollToEnd();

      // The consultant said "that is all". Score it and show the report.
      if (viva != null && viva.finished) await _finish();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyError(e,
            context: 'cases', action: 'send that to the consultant')),
      ));
    }
  }

  Future<void> _finish() async {
    try {
      await ref.read(caseSessionProvider.notifier).finish();
      if (!mounted) return;
      ref.invalidate(caseHistoryProvider);
      context.pushReplacement(
        AppRoutes.caseReport.replaceFirst(':sessionId', widget.sessionId),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(friendlyError(e, context: 'cases', action: 'mark this case')),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(caseSessionProvider);
    final session = state.session;
    final viva = state.viva;

    // Only the viva turns — the clerking is behind them and re-reading it here
    // would bury the question being asked.
    final turns = (session?.turns ?? const <CaseTurn>[])
        .where((t) => t.phase == 'presentation' || t.phase == 'viva')
        .toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(_presented ? 'The viva' : 'Present your case'),
        actions: [
          if (viva != null && viva.total > 0)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Text('${viva.index + 1} of ${viva.total}',
                    style: AppTextStyles.labelMedium
                        .copyWith(color: AppColors.textMuted)),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: turns.isEmpty
                ? const _PresentPrompt()
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                    itemCount: turns.length + (state.busy ? 1 : 0),
                    itemBuilder: (context, i) => i >= turns.length
                        ? const TypingBubble()
                        : CaseTurnBubble(turn: turns[i]),
                  ),
          ),
          ValueListenableBuilder<VoiceState>(
            valueListenable: _voice.state,
            builder: (context, voiceState, _) => voiceState == VoiceState.live
                ? _VivaLiveBar(voice: _voice)
                : _composer(context, state.busy),
          ),
        ],
      ),
    );
  }

  Widget _composer(BuildContext context, bool busy) => Container(
        padding: EdgeInsets.fromLTRB(
            14, 10, 14, 10 + MediaQuery.of(context).padding.bottom),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Speaking is the intended way to be examined; typing is the
            // fallback when the mic is refused or the call will not connect.
            IconButton(
              onPressed: _connecting ? null : _goLive,
              icon: _connecting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.mic_none_rounded),
              color: AppColors.primary,
              tooltip: 'Speak to the consultant',
            ),
            Expanded(
              child: TextField(
                controller: _input,
                enabled: !busy,
                minLines: 1,
                maxLines: 6,
                decoration: InputDecoration(
                  hintText: _presented
                      ? 'Answer the consultant…'
                      : 'Summarise the case…',
                  filled: true,
                  fillColor: AppColors.surfaceVariant,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: busy ? null : _send,
              icon: const Icon(Icons.arrow_upward_rounded),
              style: IconButton.styleFrom(backgroundColor: AppColors.primary),
            ),
          ],
        ),
      );
}

/// The consultant opens the viva, so the empty state is their line rather than
/// an instruction from the app.
class _PresentPrompt extends StatelessWidget {
  const _PresentPrompt();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('CONSULTANT',
                style:
                    AppTextStyles.overline.copyWith(color: AppColors.textMuted)),
            const SizedBox(height: 8),
            Text('Right. Present your case to me, please.',
                style: AppTextStyles.headingSmall.copyWith(height: 1.35)),
            const SizedBox(height: 14),
            Text(
              'Start with age, sex and occupation, then the presenting complaint '
              'and its duration. Keep it to a minute.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary, height: 1.5),
            ),
          ],
        ),
      );
}

/// What replaces the keyboard once the viva is live.
///
/// No send button and no text field: the consultant asks, the student answers,
/// and the transcript fills in underneath. Mute exists for a student who wants
/// to think before answering — which in a viva is the whole skill.
class _VivaLiveBar extends StatefulWidget {
  final CaseVoice voice;
  const _VivaLiveBar({required this.voice});

  @override
  State<_VivaLiveBar> createState() => _VivaLiveBarState();
}

class _VivaLiveBarState extends State<_VivaLiveBar> {
  bool _muted = false;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(
            14, 12, 14, 12 + MediaQuery.of(context).padding.bottom),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            IconButton.filled(
              onPressed: () {
                setState(() => _muted = !_muted);
                widget.voice.setMuted(_muted);
              },
              icon: Icon(_muted ? Icons.mic_off_rounded : Icons.mic_rounded),
              style: IconButton.styleFrom(
                  backgroundColor:
                      _muted ? AppColors.textMuted : AppColors.primary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                _muted ? 'Muted — the consultant is waiting' : 'Listening — just answer',
                style: AppTextStyles.bodySmall
                    .copyWith(color: AppColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => widget.voice.disconnect(),
              child: const Text('End call'),
            ),
          ],
        ),
      );
}
