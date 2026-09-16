/// Presenting the case, then the viva.
///
/// One screen for both because they are one conversation: the student
/// summarises, the consultant reacts and asks, and it runs until the plan is
/// exhausted. Splitting them would make the handover feel like a submission.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../models/case_models.dart';
import '../providers/case_provider.dart';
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
  bool _presented = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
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
          Container(
            padding: EdgeInsets.fromLTRB(
                14, 10, 14, 10 + MediaQuery.of(context).padding.bottom),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    enabled: !state.busy,
                    minLines: 1,
                    maxLines: 6,
                    decoration: InputDecoration(
                      hintText: _presented
                          ? 'Answer the consultant…'
                          : 'Summarise the case…',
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
                  onPressed: state.busy ? null : _send,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  style:
                      IconButton.styleFrom(backgroundColor: AppColors.primary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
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
