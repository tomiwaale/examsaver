import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/markdown_content.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../providers/study_set_provider.dart';

/// Explains a concept, grounded in the user's own notes where they cover it.
///
/// Two ways in, and the second is the one that matters: pass [concept] from a
/// question the user just got wrong and the explanation arrives already scoped
/// to what they misunderstood. Typing a concept cold works too, but that is
/// the commodity version — the contextual one isn't.
Future<void> showExplainSheet(
  BuildContext context, {
  String? concept,
  String? materialId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DraggableScrollableSheet(
      // Open tall when the user still has to type: at half height the
      // keyboard would cover the sheet's own input field.
      initialChildSize: concept == null ? 0.9 : 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollController) => _ExplainSheet(
        initialConcept: concept,
        materialId: materialId,
        scrollController: scrollController,
      ),
    ),
  );
}

class _ExplainSheet extends ConsumerStatefulWidget {
  final String? initialConcept;
  final String? materialId;
  final ScrollController scrollController;

  const _ExplainSheet({
    required this.initialConcept,
    required this.materialId,
    required this.scrollController,
  });

  @override
  ConsumerState<_ExplainSheet> createState() => _ExplainSheetState();
}

class _ExplainSheetState extends ConsumerState<_ExplainSheet> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialConcept ?? '');

  ConceptExplanation? _result;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Opened from a missed question — the user already told us what they want
    // explained, so don't make them press a button to say it again.
    if ((widget.initialConcept ?? '').trim().length >= 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _explain();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _concept => _controller.text.trim();

  Future<void> _explain({bool forceRefresh = false}) async {
    final concept = _concept;
    if (concept.length < 2 || _loading) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await explainConcept(
        concept: concept,
        materialId: widget.materialId,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _loading = false;
      });
    } on UpgradeRequiredException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      await UpgradeGuard.handleBackendUpgradeError(
        context,
        ref,
        reason: e.reason,
        message: e.message,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e,
            context: 'chat', action: 'explain that concept');
      });
    }
  }

  Future<void> _toggleSaved() async {
    final result = _result;
    if (result?.id == null) return;

    final next = !result!.isSaved;
    // Optimistic: the row is already stored, this only flips a flag, and
    // making the user watch a round trip to see a bookmark fill in is worse
    // than reverting on the rare failure.
    setState(() => _result = result.copyWith(isSaved: next));

    try {
      await setExplanationSaved(explanationId: result.id!, saved: next);
      if (!mounted) return;
      ref.invalidate(savedExplanationsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(next ? 'Saved to your explanations' : 'Removed'),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = result.copyWith(isSaved: !next));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(friendlyError(e, context: 'explain', action: 'save that')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.lightbulb_rounded,
                      size: 18, color: AppColors.primary),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text('Explain a concept',
                      style: AppTextStyles.headingSmall),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded,
                      color: AppColors.textMuted),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              controller: _controller,
              autofocus: widget.initialConcept == null,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.search,
              // 1500, not 200: this field is pre-filled with whole exam
              // questions from the "Explain this" chip, and a shorter cap
              // would truncate one as soon as the user edited it. Matches
              // _MAX_CONCEPT_LEN on the server.
              maxLength: 1500,
              enabled: !_loading,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _explain(),
              decoration: InputDecoration(
                hintText: 'e.g. Opportunity cost',
                counterText: '',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward_rounded,
                      color: AppColors.primary),
                  onPressed: _concept.length >= 2 && !_loading ? _explain : null,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              controller: widget.scrollController,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null)
                  _ErrorBox(message: _error!, onRetry: _explain)
                else if (_result != null) ...[
                  _SourceBadge(result: _result!),
                  const SizedBox(height: 12),
                  _ExplanationActions(
                    result: _result!,
                    onToggleSaved: _toggleSaved,
                    onRegenerate: () => _explain(forceRefresh: true),
                  ),
                  const SizedBox(height: 16),
                  MarkdownContent(_result!.explanation),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(top: 32),
                    child: Text(
                      'Type anything you want broken down — a term, a process, '
                      'a formula. If your uploaded materials cover it, the '
                      'explanation follows your own notes.',
                      textAlign: TextAlign.center,
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textMuted),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Save / regenerate row.
///
/// A cached result says so plainly. Users need to know they are reading a
/// stored answer rather than a fresh one, both so an out-of-date explanation
/// is explicable and so the regenerate button has an obvious purpose.
class _ExplanationActions extends StatelessWidget {
  final ConceptExplanation result;
  final VoidCallback onToggleSaved;
  final VoidCallback onRegenerate;

  const _ExplanationActions({
    required this.result,
    required this.onToggleSaved,
    required this.onRegenerate,
  });

  @override
  Widget build(BuildContext context) {
    final saved = result.isSaved;

    return Row(
      children: [
        if (result.id != null)
          _ActionChip(
            icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            label: saved ? 'Saved' : 'Save',
            active: saved,
            onTap: onToggleSaved,
          ),
        if (result.id != null) const SizedBox(width: 8),
        _ActionChip(
          icon: Icons.refresh_rounded,
          label: 'Regenerate',
          active: false,
          onTap: onRegenerate,
        ),
        const Spacer(),
        if (result.cached)
          Flexible(
            child: Text(
              result.createdAt == null
                  ? 'Saved answer'
                  : 'Saved ${_shortDate(result.createdAt!)}',
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption.copyWith(color: AppColors.textMuted),
            ),
          ),
      ],
    );
  }
}

String _shortDate(DateTime d) {
  final days = DateTime.now().difference(d).inDays;
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  if (days < 30) return '$days days ago';
  return '${d.day}/${d.month}/${d.year}';
}

class _ActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ActionChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.primary : AppColors.textSecondary;
    return Material(
      color: active
          ? AppColors.primary.withValues(alpha: 0.10)
          : AppColors.surfaceVariant,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppTextStyles.caption
                    .copyWith(color: color, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says where the answer came from. Without this the user can't tell a
/// syllabus-grounded explanation from a generic one, which is the only thing
/// that makes the grounded version worth more.
class _SourceBadge extends StatelessWidget {
  final ConceptExplanation result;

  const _SourceBadge({required this.result});

  @override
  Widget build(BuildContext context) {
    final grounded = result.grounded && result.sources.isNotEmpty;
    final names = result.sources.take(2).map((s) => s.title).join(', ');
    final extra =
        result.sources.length > 2 ? ' +${result.sources.length - 2} more' : '';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: grounded
            ? AppColors.success.withValues(alpha: 0.10)
            : AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            grounded ? Icons.menu_book_rounded : Icons.public_rounded,
            size: 15,
            color: grounded ? AppColors.success : AppColors.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              grounded ? 'From $names$extra' : 'From general knowledge',
              style: AppTextStyles.caption.copyWith(
                color:
                    grounded ? AppColors.textPrimary : AppColors.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorBox({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message,
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textPrimary)),
          const SizedBox(height: 10),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}
