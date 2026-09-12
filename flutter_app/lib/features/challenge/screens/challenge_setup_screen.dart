import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../providers/challenge_provider.dart';

class ChallengeSetupScreen extends ConsumerStatefulWidget {
  final String opponentId;
  final String opponentName;
  final String? materialId;
  final String? materialTitle;

  const ChallengeSetupScreen({
    super.key,
    required this.opponentId,
    required this.opponentName,
    this.materialId,
    this.materialTitle,
  });

  @override
  ConsumerState<ChallengeSetupScreen> createState() =>
      _ChallengeSetupScreenState();
}

class _ChallengeSetupScreenState extends ConsumerState<ChallengeSetupScreen> {
  final _topicCtrl = TextEditingController();
  bool _useMaterial = false;
  int _questionCount = 5;
  int _timePerQuestion = 15;
  bool _loading = false;

  static const _questionOptions = [3, 5, 10, 15];
  static const _timerOptions = [10, 15, 20, 30];

  @override
  void initState() {
    super.initState();
    if (widget.materialId != null) _useMaterial = true;
  }

  @override
  void dispose() {
    _topicCtrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final topic = _topicCtrl.text.trim();
    if (!_useMaterial && topic.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a topic for the challenge')),
      );
      return;
    }
    setState(() => _loading = true);
    try {
      final sessionId =
          await ref.read(challengeProvider.notifier).createSession(
                opponentId: widget.opponentId,
                questionCount: _questionCount,
                timePerQuestion: _timePerQuestion,
                topic: _useMaterial ? null : topic,
                materialId: _useMaterial ? widget.materialId : null,
                materialTitle: _useMaterial ? widget.materialTitle : null,
              );
      if (mounted) {
        ref.invalidate(activeChallengesProvider);
        context.push('/challenge/pending/$sessionId');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(friendlyError(e,
                  context: 'send-challenge', action: 'send the challenge')),
              backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Setup Challenge')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Opponent
            Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.12),
                  child: Text(
                    widget.opponentName[0].toUpperCase(),
                    style: AppTextStyles.headingSmall
                        .copyWith(color: AppColors.primary),
                  ),
                ),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Challenging',
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textMuted)),
                    Text(widget.opponentName,
                        style: AppTextStyles.headingSmall),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 32),

            // Topic mode toggle (only show if material provided)
            if (widget.materialId != null) ...[
              const Text('QUIZ SOURCE', style: AppTextStyles.overline),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                        child: _ModeChip(
                            label: 'Any Topic',
                            selected: !_useMaterial,
                            onTap: () => setState(() => _useMaterial = false))),
                    const SizedBox(width: 8),
                    Expanded(
                        child: _ModeChip(
                            label: 'From Material',
                            selected: _useMaterial,
                            onTap: () => setState(() => _useMaterial = true))),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],

            // Topic input or material label
            if (!_useMaterial) ...[
              const Text('TOPIC', style: AppTextStyles.overline),
              const SizedBox(height: 10),
              TextField(
                controller: _topicCtrl,
                decoration: const InputDecoration(
                  hintText:
                      'e.g. World War 2, Python basics, Photosynthesis...',
                  prefixIcon: Icon(Icons.lightbulb_outline_rounded),
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
            ] else ...[
              const Text('MATERIAL', style: AppTextStyles.overline),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.description_outlined,
                        color: AppColors.primary, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(widget.materialTitle ?? 'Material',
                          style: AppTextStyles.bodyMedium),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 28),

            // Question count
            const Text('QUESTIONS', style: AppTextStyles.overline),
            const SizedBox(height: 10),
            Row(
              children: _questionOptions
                  .map((n) => Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: _OptionChip(
                          label: '$n',
                          selected: _questionCount == n,
                          onTap: () => setState(() => _questionCount = n),
                        ),
                      ))
                  .toList(),
            ),

            const SizedBox(height: 28),

            // Timer per question
            const Text('TIME PER QUESTION', style: AppTextStyles.overline),
            const SizedBox(height: 10),
            Row(
              children: _timerOptions
                  .map((t) => Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: _OptionChip(
                          label: '${t}s',
                          selected: _timePerQuestion == t,
                          onTap: () => setState(() => _timePerQuestion = t),
                        ),
                      ))
                  .toList(),
            ),

            const SizedBox(height: 40),
            ExamSaverButton(
              label: 'Send Challenge ⚡',
              loading: _loading,
              onTap: _send,
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _ModeChip(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(
          child: Text(label,
              style: AppTextStyles.labelMedium.copyWith(
                color: selected ? Colors.white : AppColors.textSecondary,
              )),
        ),
      ),
    );
  }
}

class _OptionChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _OptionChip(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: selected ? AppColors.primary : AppColors.border),
        ),
        child: Text(label,
            style: AppTextStyles.labelMedium.copyWith(
              color: selected ? Colors.white : AppColors.textSecondary,
            )),
      ),
    );
  }
}
