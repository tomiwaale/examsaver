import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../providers/competition_provider.dart';

/// Resolves an invite code to a competition and redirects to its detail page.
class CompetitionCodeScreen extends ConsumerWidget {
  final String code;
  const CompetitionCodeScreen({super.key, required this.code});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(competitionByCodeProvider(code));

    return async.when(
      loading: () => const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      ),
      error: (e, _) => Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(backgroundColor: AppColors.background, elevation: 0),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.link_off_rounded,
                    color: AppColors.error, size: 48),
                const SizedBox(height: 12),
                const Text('Something went wrong',
                    style: AppTextStyles.labelLarge),
                const SizedBox(height: 6),
                Text(e.toString(),
                    style: AppTextStyles.bodySmall,
                    textAlign: TextAlign.center),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: () => context.go('/competitions'),
                  child: const Text('Back'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (competition) {
        if (competition == null) {
          return Scaffold(
            backgroundColor: AppColors.background,
            appBar: AppBar(backgroundColor: AppColors.background, elevation: 0),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.search_off_rounded,
                        color: AppColors.textMuted, size: 48),
                    const SizedBox(height: 12),
                    const Text('Code not found',
                        style: AppTextStyles.labelLarge),
                    const SizedBox(height: 6),
                    Text(
                      'No competition matched the code "$code".',
                      style: AppTextStyles.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: () => context.go('/competitions'),
                      child: const Text('Back'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        // Found — redirect to the detail screen, carrying the code: an
        // invite-only competition is invisible until you've joined, and the
        // code is both what makes it readable and what the join checks.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          context.pushReplacement(
            '/competitions/${competition.id}?code=${Uri.encodeComponent(code)}',
          );
        });

        return const Scaffold(
          backgroundColor: AppColors.background,
          body: Center(
            child: CircularProgressIndicator(color: AppColors.primary),
          ),
        );
      },
    );
  }
}
