import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';

class _Subject {
  final String name;
  final IconData icon;
  _Subject(this.name, this.icon);
}

class OnboardingSubjectScreen extends StatefulWidget {
  const OnboardingSubjectScreen({super.key});

  @override
  State<OnboardingSubjectScreen> createState() =>
      _OnboardingSubjectScreenState();
}

class _OnboardingSubjectScreenState extends State<OnboardingSubjectScreen> {
  final Set<String> _selected = {};
  final _searchCtrl = TextEditingController();

  final _allSubjects = [
    // Medical & health sciences
    _Subject('Anatomy', Icons.accessibility_new_rounded),
    _Subject('Physiology', Icons.favorite_rounded),
    _Subject('Biochemistry', Icons.bloodtype_rounded),
    _Subject('Pharmacology', Icons.medication_rounded),
    _Subject('Pathology', Icons.coronavirus_rounded),
    _Subject('Microbiology', Icons.bug_report_rounded),
    _Subject('Immunology', Icons.shield_rounded),
    _Subject('Histology', Icons.grain_rounded),
    _Subject('Embryology', Icons.child_care_rounded),
    _Subject('Medicine', Icons.local_hospital_rounded),
    _Subject('Surgery', Icons.medical_services_rounded),
    _Subject('Obstetrics & Gynaecology', Icons.pregnant_woman_rounded),
    _Subject('Paediatrics', Icons.child_friendly_rounded),
    _Subject('Psychiatry', Icons.psychology_rounded),
    _Subject('Community Medicine', Icons.groups_rounded),
    _Subject('Nursing', Icons.vaccines_rounded),
    _Subject('Public Health', Icons.health_and_safety_rounded),
    // General academics
    _Subject('Biology', Icons.biotech_rounded),
    _Subject('Calculus', Icons.functions_rounded),
    _Subject('Modern History', Icons.account_balance_rounded),
    _Subject('Psychology', Icons.self_improvement_rounded),
    _Subject('Linguistics', Icons.language_rounded),
    _Subject('Organic Chemistry', Icons.science_rounded),
    _Subject('Art History', Icons.brush_rounded),
    _Subject('Computer Science', Icons.computer_rounded),
    _Subject('Macroeconomics', Icons.trending_up_rounded),
    _Subject('Physics', Icons.bolt_rounded),
    _Subject('Literature', Icons.auto_stories_rounded),
    _Subject('Statistics', Icons.bar_chart_rounded),
  ];

  List<_Subject> get _filtered {
    final q = _searchCtrl.text.toLowerCase();
    if (q.isEmpty) return _allSubjects;
    return _allSubjects.where((s) => s.name.toLowerCase().contains(q)).toList();
  }

  Future<void> _goToRegister() async {
    await OnboardingService.markCompleted();
    if (!mounted) return;
    context.go(AppRoutes.register);
  }

  Future<void> _skipToLogin() async {
    await OnboardingService.markCompleted();
    if (!mounted) return;
    context.go(AppRoutes.login);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('ONBOARDING • STEP 02', style: AppTextStyles.overline),
                  Text('50%', style: AppTextStyles.overline),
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
                  value: 0.5,
                  minHeight: 4,
                  backgroundColor: AppColors.surfaceVariant,
                  valueColor: AlwaysStoppedAnimation(AppColors.accent),
                ),
              ),
              const SizedBox(height: 36),
              const Text('What are you\nstudying?',
                  style: AppTextStyles.displayMedium),
              const SizedBox(height: 8),
              Text(
                'Select your subjects to help our AI craft a personalised curriculum.',
                style: AppTextStyles.bodyMedium
                    .copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 24),
              // Search
              TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText:
                      'Search subjects (e.g. Quantum Physics, Literature)',
                  prefixIcon: const Icon(Icons.search_rounded,
                      color: AppColors.textMuted),
                  filled: true,
                  fillColor: AppColors.surfaceVariant,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: _filtered.map((s) {
                      final sel = _selected.contains(s.name);
                      return GestureDetector(
                        onTap: () => setState(() {
                          sel
                              ? _selected.remove(s.name)
                              : _selected.add(s.name);
                        }),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: sel ? AppColors.primary : AppColors.surface,
                            borderRadius: BorderRadius.circular(32),
                            border: Border.all(
                              color: sel ? AppColors.primary : AppColors.border,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (sel)
                                const Icon(Icons.check_rounded,
                                    size: 14, color: Colors.white),
                              if (sel) const SizedBox(width: 4),
                              Icon(s.icon,
                                  size: 14,
                                  color: sel
                                      ? Colors.white
                                      : AppColors.textSecondary),
                              const SizedBox(width: 6),
                              Text(
                                s.name,
                                style: AppTextStyles.labelLarge.copyWith(
                                  color: sel
                                      ? Colors.white
                                      : AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "Don't see your subject? Use the search bar to find specialised topics.",
                style: AppTextStyles.caption.copyWith(
                  color: AppColors.textMuted,
                  fontStyle: FontStyle.italic,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: ExamSaverButton(
                      label: 'Back',
                      variant: ExamSaverButtonVariant.ghost,
                      onTap: () => context.go(AppRoutes.onboardingGoal),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ExamSaverButton(
                      label: 'Continue →',
                      onTap: _selected.isNotEmpty ? _goToRegister : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
