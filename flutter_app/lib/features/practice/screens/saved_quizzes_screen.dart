import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../models/saved_quiz.dart';
import '../providers/saved_quizzes_provider.dart';
import '../widgets/saved_quiz_card.dart';

/// The library of every quiz the user has generated, so nothing is lost and
/// any of them can be redone.
class SavedQuizzesScreen extends ConsumerStatefulWidget {
  const SavedQuizzesScreen({super.key});

  @override
  ConsumerState<SavedQuizzesScreen> createState() => _SavedQuizzesScreenState();
}

enum _QuizFilter { all, mcq, fillBlank, unattempted }

class _SavedQuizzesScreenState extends ConsumerState<SavedQuizzesScreen> {
  final _searchController = TextEditingController();
  String _search = '';
  _QuizFilter _filter = _QuizFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quizzesAsync = ref.watch(savedQuizzesProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: const Text('Saved Quizzes', style: AppTextStyles.headingSmall),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async => ref.invalidate(savedQuizzesProvider),
          child: quizzesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => _ScrollableMessage(
              icon: Icons.cloud_off_rounded,
              title: "Couldn't load your quizzes",
              message: friendlyError(e,
                  context: 'practice', action: 'load your saved quizzes'),
              onRetry: () => ref.invalidate(savedQuizzesProvider),
            ),
            data: (quizzes) {
              if (quizzes.isEmpty) return const _EmptyLibrary();

              final visible = _applyFilters(quizzes);

              return CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: _SummaryStrip(quizzes: quizzes),
                  ),
                  SliverToBoxAdapter(child: _searchField()),
                  SliverToBoxAdapter(child: _filterChips(quizzes)),
                  if (visible.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: _NoMatches(),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 100),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (_, i) => Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: SavedQuizCard(quiz: visible[i]),
                          ),
                          childCount: visible.length,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  List<SavedQuiz> _applyFilters(List<SavedQuiz> quizzes) {
    final query = _search.trim().toLowerCase();
    return quizzes.where((q) {
      final matchesFilter = switch (_filter) {
        _QuizFilter.all => true,
        _QuizFilter.mcq => q.isMcq,
        _QuizFilter.fillBlank => !q.isMcq,
        _QuizFilter.unattempted => !q.hasBeenAttempted,
      };
      if (!matchesFilter) return false;
      if (query.isEmpty) return true;
      return q.title.toLowerCase().contains(query) ||
          q.materialTitle.toLowerCase().contains(query);
    }).toList();
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _search = v),
        style: AppTextStyles.bodyMedium,
        decoration: InputDecoration(
          hintText: 'Search quizzes or materials',
          hintStyle: AppTextStyles.bodyMedium
              .copyWith(color: AppColors.textMuted),
          prefixIcon: const Icon(Icons.search_rounded,
              color: AppColors.textSecondary, size: 20),
          suffixIcon: _search.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                ),
          filled: true,
          fillColor: AppColors.surface,
          contentPadding: const EdgeInsets.symmetric(vertical: 4),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Widget _filterChips(List<SavedQuiz> quizzes) {
    final unattempted = quizzes.where((q) => !q.hasBeenAttempted).length;

    final chips = <(_QuizFilter, String)>[
      (_QuizFilter.all, 'All ${quizzes.length}'),
      (_QuizFilter.mcq, 'Multiple choice'),
      (_QuizFilter.fillBlank, 'Fill in the blank'),
      if (unattempted > 0) (_QuizFilter.unattempted, 'Never taken $unattempted'),
    ];

    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final (value, label) = chips[i];
          final selected = _filter == value;
          return GestureDetector(
            onTap: () => setState(() => _filter = value),
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: selected ? AppColors.primary : AppColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                label,
                style: AppTextStyles.labelSmall.copyWith(
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ── Summary strip ─────────────────────────────────────────────────────────────

class _SummaryStrip extends StatelessWidget {
  final List<SavedQuiz> quizzes;
  const _SummaryStrip({required this.quizzes});

  @override
  Widget build(BuildContext context) {
    final attempted = quizzes.where((q) => q.hasBeenAttempted).toList();
    final totalAttempts =
        quizzes.fold<int>(0, (sum, q) => sum + q.attemptCount);
    final avgBest = attempted.isEmpty
        ? null
        : attempted.fold<double>(0, (sum, q) => sum + (q.bestScorePct ?? 0)) /
            attempted.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          gradient: AppColors.primaryGradient,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            _Stat(value: '${quizzes.length}', label: 'Saved'),
            const _Divider(),
            _Stat(value: '$totalAttempts', label: 'Attempts'),
            const _Divider(),
            _Stat(
              value: avgBest == null ? '—' : '${avgBest.round()}%',
              label: 'Avg best',
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String value;
  final String label;
  const _Stat({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(value,
              style: AppTextStyles.headingMedium
                  .copyWith(color: Colors.white)),
          const SizedBox(height: 2),
          Text(label,
              style:
                  AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
        ],
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, height: 30, color: Colors.white24);
  }
}

// ── Empty / error states ──────────────────────────────────────────────────────

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(30, 80, 30, 30),
      children: [
        const Icon(Icons.bookmark_border_rounded,
            size: 56, color: AppColors.textMuted),
        const SizedBox(height: 16),
        const Text('No saved quizzes yet',
            textAlign: TextAlign.center, style: AppTextStyles.headingSmall),
        const SizedBox(height: 8),
        Text(
          'Every quiz you generate is saved here automatically, so you can '
          'come back and redo it any time.',
          textAlign: TextAlign.center,
          style: AppTextStyles.bodyMedium
              .copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 24),
        Center(
          child: ElevatedButton.icon(
            onPressed: () => context.go('/practice'),
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding:
                  const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            label: const Text('Generate a quiz'),
          ),
        ),
      ],
    );
  }
}

class _NoMatches extends StatelessWidget {
  const _NoMatches();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 40, 30, 60),
      child: Column(
        children: [
          const Icon(Icons.search_off_rounded,
              size: 44, color: AppColors.textMuted),
          const SizedBox(height: 12),
          Text('No quizzes match that',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}

class _ScrollableMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final VoidCallback onRetry;

  const _ScrollableMessage({
    required this.icon,
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(30, 80, 30, 30),
      children: [
        Icon(icon, size: 48, color: AppColors.textMuted),
        const SizedBox(height: 14),
        Text(title,
            textAlign: TextAlign.center, style: AppTextStyles.headingSmall),
        const SizedBox(height: 8),
        Text(message,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary)),
        const SizedBox(height: 20),
        Center(
          child: TextButton(onPressed: onRetry, child: const Text('Try again')),
        ),
      ],
    );
  }
}
