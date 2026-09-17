/// The clerking itself.
///
/// Text input for now; the mic replaces it once LiveKit is wired to the app.
/// The shape is already voice-first — one utterance at a time, a transcript
/// that builds underneath, and no form — so swapping the input does not disturb
/// anything above it.
///
/// Three speakers get three treatments: the student in indigo, the patient in
/// plain Inter because he is a person, and the examiner in a monospaced,
/// warm-grounded block because a finding is read off a chart and is not
/// conversation.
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
import '../widgets/phase_rail.dart';

class CaseSessionScreen extends ConsumerStatefulWidget {
  final String sessionId;
  const CaseSessionScreen({super.key, required this.sessionId});

  @override
  ConsumerState<CaseSessionScreen> createState() => _CaseSessionScreenState();
}

class _CaseSessionScreenState extends ConsumerState<CaseSessionScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _voice = CaseVoice();
  bool _connecting = false;

  @override
  void initState() {
    super.initState();
    // Resume from the server rather than trusting whatever the widget tree
    // happens to hold: a student may arrive here from a notification, a deep
    // link, or a process the OS killed on the ward.
    final existing = ref.read(caseSessionProvider).session;
    if (existing == null || existing.sessionId != widget.sessionId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(caseSessionProvider.notifier).resume(widget.sessionId);
      });
    }
  }

  @override
  void dispose() {
    _voice.dispose();
    // The worker stays in the room otherwise, and audio keeps being billed.
    unawaited(ref.read(caseSessionProvider.notifier).stopFollowing());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Hand the microphone to the patient.
  ///
  /// Turns arrive over Postgres Changes once this is live, because the worker
  /// writes them from its own process — so the feed is started BEFORE the room,
  /// or the patient's first line lands before anything is listening for it.
  Future<void> _goLive() async {
    setState(() => _connecting = true);
    try {
      ref.read(caseSessionProvider.notifier).followTurns(widget.sessionId);
      final grant = await fetchVoiceGrant(widget.sessionId);
      await _voice.connect(url: grant.url, token: grant.token);
      if (!mounted) return;

      if (_voice.state.value == VoiceState.micDenied) {
        _snack('ExamSaver needs the microphone to clerk by voice. '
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
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    });
  }

  /// Move to another section by tapping the rail.
  ///
  /// The spoken form — "that's all for the bio-data, let's move on" — is the
  /// one a student clerking by voice will use. This exists so a refused
  /// microphone is never the thing that traps someone in bio-data.
  Future<void> _moveToPhase(String phase) async {
    try {
      await ref.read(caseSessionProvider.notifier).setPhase(phase: phase);
      _scrollToEnd();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            friendlyError(e, context: 'cases', action: 'change section')),
      ));
    }
  }

  Future<void> _say() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    _scrollToEnd();
    try {
      await ref.read(caseSessionProvider.notifier).say(text);
      _scrollToEnd();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            friendlyError(e, context: 'cases', action: 'ask that question')),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(caseSessionProvider);
    final session = state.session;

    if (session == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('Clerking')),
        body: Center(
          child: state.error != null
              ? Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    friendlyError(state.error!,
                        context: 'cases', action: 'open this session'),
                    style: AppTextStyles.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                )
              : const CircularProgressIndicator(),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(session.phaseLabel),
        actions: [
          TextButton(
            onPressed: () => _confirmPresent(session),
            child: const Text('Present'),
          ),
        ],
      ),
      body: Column(
        children: [
          PhaseRail(
            index: session.phaseIndex,
            onTap: state.busy ? null : _moveToPhase,
          ),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              itemCount: session.turns.length + (state.busy ? 1 : 0),
              itemBuilder: (context, i) {
                if (i >= session.turns.length) return const TypingBubble();
                return CaseTurnBubble(turn: session.turns[i]);
              },
            ),
          ),
          // The credit chip is the only place a mark is ever shown live. It is
          // also the only way a student tells us the recogniser misheard them.
          if (state.justCredited.isNotEmpty)
            _CreditChip(count: state.justCredited.length),
          _Composer(
            controller: _input,
            busy: state.busy,
            onSend: _say,
            voice: _voice,
            connecting: _connecting,
            onGoLive: _goLive,
          ),
        ],
      ),
    );
  }

  Future<void> _confirmPresent(CaseSession session) async {
    final ready = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => const _BeforeYouPresentSheet(),
    );
    if (ready != true || !mounted) return;
    context.push(
      AppRoutes.casePresent.replaceFirst(':sessionId', session.sessionId),
    );
  }
}

// ── The composer ─────────────────────────────────────────────────────────────

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final bool busy;
  final VoidCallback onSend;
  final CaseVoice voice;
  final bool connecting;
  final VoidCallback onGoLive;

  const _Composer({
    required this.controller,
    required this.busy,
    required this.onSend,
    required this.voice,
    required this.connecting,
    required this.onGoLive,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<VoiceState>(
        valueListenable: voice.state,
        builder: (context, voiceState, _) => voiceState == VoiceState.live
            ? _LiveBar(voice: voice)
            : _typing(context, voiceState),
      );

  Widget _typing(BuildContext context, VoiceState voiceState) => Container(
        padding: EdgeInsets.fromLTRB(
            14, 10, 14, 10 + MediaQuery.of(context).padding.bottom),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            // Voice is the intended way in; typing is the fallback when the
            // mic is refused or the call will not connect.
            IconButton(
              onPressed: connecting ? null : onGoLive,
              icon: connecting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.mic_none_rounded),
              color: AppColors.primary,
              tooltip: 'Talk to the patient',
            ),
            Expanded(
              child: TextField(
                controller: controller,
                enabled: !busy,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                decoration: InputDecoration(
                  hintText: 'Ask the patient…',
                  filled: true,
                  fillColor: AppColors.surfaceVariant,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: busy ? null : onSend,
              icon: const Icon(Icons.arrow_upward_rounded),
              style: IconButton.styleFrom(backgroundColor: AppColors.primary),
            ),
          ],
        ),
      );
}

/// What replaces the keyboard once the call is live.
///
/// No send button and no text field: the student talks, the worker decides when
/// they have finished, and the transcript fills in underneath. The only control
/// is mute, for a student who wants to think.
class _LiveBar extends StatefulWidget {
  final CaseVoice voice;
  const _LiveBar({required this.voice});

  @override
  State<_LiveBar> createState() => _LiveBarState();
}

class _LiveBarState extends State<_LiveBar> {
  bool _muted = false;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(
            16, 14, 16, 14 + MediaQuery.of(context).padding.bottom),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: ValueListenableBuilder<bool>(
          valueListenable: widget.voice.agentSpeaking,
          builder: (context, speaking, _) => Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: _muted
                      ? AppColors.textMuted.withValues(alpha: 0.15)
                      : AppColors.primary,
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  onPressed: () async {
                    setState(() => _muted = !_muted);
                    await widget.voice.setMuted(_muted);
                  },
                  icon: Icon(_muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                      color: _muted ? AppColors.textMuted : Colors.white,
                      size: 21),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  _muted
                      ? 'Muted — the patient cannot hear you'
                      : speaking
                          // Said plainly rather than shown as a waveform: a
                          // student who talks over the patient loses the answer.
                          ? 'The patient is speaking…'
                          : 'Listening — just talk',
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
        ),
      );
}

class _CreditChip extends StatelessWidget {
  final int count;
  const _CreditChip({required this.count});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: AppColors.success.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            count == 1 ? 'Counted — 1 mark' : 'Counted — $count marks',
            style: AppTextStyles.caption.copyWith(color: AppColors.success),
          ),
        ),
      );
}

// ── Before you present ───────────────────────────────────────────────────────

/// Three questions students forget under pressure, and all three are marked.
/// The boxes do not gate the button: this is a mirror, not a lock, and a student
/// who presses on with two unticked has told us something about the case.
class _BeforeYouPresentSheet extends StatefulWidget {
  const _BeforeYouPresentSheet();

  @override
  State<_BeforeYouPresentSheet> createState() => _BeforeYouPresentSheetState();
}

class _BeforeYouPresentSheetState extends State<_BeforeYouPresentSheet> {
  final _checked = <int>{};

  static const _items = [
    ('Did you summarise back to the patient?',
        'A short read-back of the story in his own terms.'),
    ('Did you safety-net?', 'What to look for, when to come back.'),
    ('Did you ask what he is worried about?',
        'His ideas, concerns and expectations.'),
  ];

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.of(context).padding.bottom),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Before you present', style: AppTextStyles.headingSmall),
            const SizedBox(height: 6),
            Text(
              'These three are marked, and students forget them under pressure.',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < _items.length; i++)
              InkWell(
                onTap: () => setState(() =>
                    _checked.contains(i) ? _checked.remove(i) : _checked.add(i)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _checked.contains(i)
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        color: _checked.contains(i)
                            ? AppColors.success
                            : AppColors.border,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_items[i].$1,
                                style: AppTextStyles.labelLarge),
                            const SizedBox(height: 2),
                            Text(_items[i].$2,
                                style: AppTextStyles.bodySmall
                                    .copyWith(color: AppColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Go back'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary),
                    child: const Text('Present'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
}
