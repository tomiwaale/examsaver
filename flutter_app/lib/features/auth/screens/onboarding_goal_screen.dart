import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/services/funnel.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';

class _GoalOption {
  /// Stored value — must match the profiles.study_goal check (migration 113).
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color iconBg;
  _GoalOption(this.id, this.title, this.subtitle, this.icon, this.iconBg);
}

class OnboardingGoalScreen extends StatefulWidget {
  const OnboardingGoalScreen({super.key});

  @override
  State<OnboardingGoalScreen> createState() => _OnboardingGoalScreenState();
}

class _OnboardingGoalScreenState extends State<OnboardingGoalScreen> {
  int _selected = -1;

  final _goals = [
    _GoalOption(
      'ace_exams',
      'Ace exams',
      'Prepare for finals, certifications, or entrance tests with high-intensity focus modes.',
      Icons.school_rounded,
      AppColors.primaryLight,
    ),
    _GoalOption(
      'master_skill',
      'Master a skill',
      'Dive deep into complex subjects like coding, languages, or design.',
      Icons.psychology_rounded,
      AppColors.accent,
    ),
    _GoalOption(
      'daily_habit',
      'Daily learning habit',
      'Curated micro-learning sessions designed to fit into your busy schedule.',
      Icons.menu_book_rounded,
      AppColors.info,
    ),
  ];

  @override
  void initState() {
    super.initState();
    Funnel.track('onboarding_started');
  }

  Future<void> _continue() async {
    final goal = _goals[_selected].id;
    Funnel.track('goal_selected', {'goal': goal});
    await OnboardingService.saveGoal(goal);
    if (!mounted) return;
    context.go(AppRoutes.onboardingSubject);
  }

  Future<void> _skipToLogin() async {
    await OnboardingService.markCompleted();
    if (!mounted) return;
    context.go(AppRoutes.login);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),
              // Progress bar
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'ONBOARDING • STEP 01',
                    style: AppTextStyles.overline,
                  ),
                  Text('25%', style: AppTextStyles.overline),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _skipToLogin,
                  child: const Text('Already have an account? Sign in'),
                ),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: const LinearProgressIndicator(
                  value: 0.25,
                  minHeight: 4,
                  backgroundColor: AppColors.surfaceVariant,
                  valueColor: AlwaysStoppedAnimation(AppColors.accent),
                ),
              ),
              const SizedBox(height: 36),
              const Text(
                "What's your\nprimary goal?",
                style: AppTextStyles.displayMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Help us customize your experience to match your learning journey.',
                style: AppTextStyles.bodyMedium.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 32),
              Expanded(
                child: ListView.separated(
                  itemCount: _goals.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 14),
                  itemBuilder: (ctx, i) {
                    final g = _goals[i];
                    final selected = _selected == i;
                    return GestureDetector(
                      onTap: () => setState(() => _selected = i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: selected
                              ? AppColors.primary.withValues(alpha: 0.06)
                              : AppColors.surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color:
                                selected ? AppColors.primary : AppColors.border,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: g.iconBg.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Icon(g.icon, color: g.iconBg, size: 26),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(g.title,
                                      style: AppTextStyles.headingSmall),
                                  const SizedBox(height: 4),
                                  Text(g.subtitle,
                                      style: AppTextStyles.bodySmall.copyWith(
                                          color: AppColors.textSecondary)),
                                ],
                              ),
                            ),
                            if (selected)
                              const Icon(Icons.check_circle_rounded,
                                  color: AppColors.primary, size: 22),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
              ExamSaverButton(
                label: 'Continue →',
                onTap: _selected >= 0 ? _continue : null,
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
