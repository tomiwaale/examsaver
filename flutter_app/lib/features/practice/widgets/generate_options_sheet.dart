import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../billing/models/subscription_model.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../billing/screens/paywall_screen.dart';
import '../providers/study_set_provider.dart';

// ── Public enum ───────────────────────────────────────────────────────────────

enum StudySetType { mcq, flashcard, fillBlank, summary }

extension StudySetTypeRoute on StudySetType {
  /// Path segment under `/practice/`. Kept here rather than at the call sites
  /// because the plural on `flashcards` is easy to get wrong, and a wrong
  /// segment is a route miss at runtime rather than a compile error.
  String get routeSegment => switch (this) {
        StudySetType.mcq => 'mcq',
        StudySetType.flashcard => 'flashcards',
        StudySetType.fillBlank => 'fill-blank',
        StudySetType.summary => 'summary',
      };
}

// ── Public entry point ────────────────────────────────────────────────────────

/// Shows the generation options sheet and returns the chosen [GenerateParams],
/// or null if the user dismissed without choosing.
///
/// When [hasExisting] is true the sheet opens on the already-generated set
/// instead of the form, and the params it returns then carry default
/// difficulty/USMLE and a null count — which is exactly the combination
/// [flashcardSessionProvider] and friends treat as "serve from cache", so no
/// AI call is made. Anything returned from the form carries an explicit count
/// and therefore always regenerates.
///
/// The caller navigates; this sheet never pushes a route itself.
Future<GenerateParams?> showGenerateOptionsSheet({
  required BuildContext context,
  required StudySetType type,
  required String materialId,
  String? materialTitle,
  bool hasExisting = false,
}) {
  return showModalBottomSheet<GenerateParams>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => GenerateOptionsSheet(
      type: type,
      materialId: materialId,
      materialTitle: materialTitle,
      hasExisting: hasExisting,
    ),
  );
}

// ── Sheet widget ──────────────────────────────────────────────────────────────

class GenerateOptionsSheet extends ConsumerStatefulWidget {
  final StudySetType type;
  final String materialId;

  /// Carried into the returned params so the session screen has a title to
  /// show before the set has loaded.
  final String? materialTitle;

  /// Whether a set already exists for this material and type. Drives which
  /// view the sheet opens on.
  final bool hasExisting;

  const GenerateOptionsSheet({
    super.key,
    required this.type,
    required this.materialId,
    this.materialTitle,
    this.hasExisting = false,
  });

  @override
  ConsumerState<GenerateOptionsSheet> createState() =>
      _GenerateOptionsSheetState();
}

class _GenerateOptionsSheetState extends ConsumerState<GenerateOptionsSheet> {
  late int _count;
  String _difficulty = 'basic';
  bool _usmleMode = false;

  /// Set once the user chooses to regenerate over an existing set, which swaps
  /// the sheet from the cached-content view to the form.
  bool _showGenerateForm = false;

  @override
  void initState() {
    super.initState();
    final plan = ref.read(planTierProvider);
    // Default = 10, but clamped to free plan's fixed 5
    _count = plan == PlanTier.free ? 5 : 10;
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  int _maxForPlan(PlanTier plan) => switch (plan) {
        PlanTier.premium => 100,
        PlanTier.standard => 50,
        PlanTier.free => 5,
      };

  String get _typeLabel => switch (widget.type) {
        StudySetType.mcq => 'MCQs',
        StudySetType.flashcard => 'Flashcards',
        StudySetType.fillBlank => 'Fill-in-Blanks',
        StudySetType.summary => 'Summary',
      };

  String _itemLabel(int n) => switch (widget.type) {
        StudySetType.mcq => n == 1 ? 'Question' : 'Questions',
        StudySetType.flashcard => n == 1 ? 'Flashcard' : 'Flashcards',
        StudySetType.fillBlank => n == 1 ? 'Fill-in-Blank' : 'Fill-in-Blanks',
        StudySetType.summary => 'Summary',
      };

  String _planLabel(PlanTier plan) => switch (plan) {
        PlanTier.free => 'Free',
        PlanTier.standard => 'Standard',
        PlanTier.premium => 'Premium',
      };

  Color _planColor(PlanTier plan) => switch (plan) {
        PlanTier.free => AppColors.textSecondary,
        PlanTier.standard => AppColors.info,
        PlanTier.premium => AppColors.gold,
      };

  // ── Actions ────────────────────────────────────────────────────────────────

  void _generate() {
    // An explicit count is what forces a fresh generation: the providers treat
    // basic + no-USMLE + null count as a cache hit, so a form submission that
    // left every control alone would otherwise return the old set silently.
    Navigator.of(context).pop(GenerateParams(
      materialId: widget.materialId,
      materialTitle: widget.materialTitle,
      difficulty: _difficulty,
      usmleMode: _usmleMode,
      count: _count,
    ));
  }

  /// Return params that resolve to the already-generated set.
  void _practiceNow([FlashcardStudyMode mode = FlashcardStudyMode.dueOnly]) {
    Navigator.of(context).pop(GenerateParams(
      materialId: widget.materialId,
      materialTitle: widget.materialTitle,
      // Every other field stays default so this reads as a cache hit.
      flashcardMode: widget.type == StudySetType.flashcard
          ? mode
          : FlashcardStudyMode.allCards,
    ));
  }

  Future<void> _openPaywall(UpgradeReason reason) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        maxChildSize: 0.97,
        minChildSize: 0.6,
        builder: (_, __) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: PaywallScreen(reason: reason),
        ),
      ),
    );
    await ref.read(subscriptionProvider.notifier).fetchStatus();
    if (!mounted) return;
    // After a potential upgrade, re-clamp the count to new plan limits
    final newPlan = ref.read(planTierProvider);
    setState(() {
      _count = _count.clamp(5, _maxForPlan(newPlan));
    });
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(planTierProvider);
    final isFree = plan == PlanTier.free;
    final maxCount = _maxForPlan(plan);
    // Nothing cached means there is nothing to show but the form.
    final showForm = !widget.hasExisting || _showGenerateForm;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 32,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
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

          // Title + plan badge
          Row(
            children: [
              Flexible(
                child: Text(
                  showForm ? 'Generate $_typeLabel' : _typeLabel,
                  style: AppTextStyles.headingMedium,
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _planColor(plan).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _planLabel(plan),
                  style: AppTextStyles.labelSmall
                      .copyWith(color: _planColor(plan)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.hasExisting && !showForm
                ? 'Ready to practise — or generate a fresh set'
                : 'Choose your options before generating',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 24),

          // ── Already-generated view ───────────────────────────────────────
          if (widget.hasExisting && !showForm) ...[
            if (widget.type == StudySetType.flashcard) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.12),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Spaced Repetition',
                        style: AppTextStyles.labelLarge),
                    const SizedBox(height: 6),
                    Text(
                      'Cards not yet due are never shown — spaced repetition '
                      'schedules when each card comes back.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: () =>
                            _practiceNow(FlashcardStudyMode.dueOnly),
                        icon: const Icon(Icons.schedule_rounded,
                            color: Colors.white),
                        label: const Text('Review Due Cards'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          textStyle: AppTextStyles.buttonTextSmall
                              .copyWith(fontSize: 15),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () => _practiceNow(FlashcardStudyMode.allCards),
                  icon: const Icon(Icons.layers_rounded,
                      color: AppColors.primary),
                  label: const Text('Study All Cards'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: const BorderSide(color: AppColors.primary),
                    textStyle:
                        AppTextStyles.buttonTextSmall.copyWith(fontSize: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ] else ...[
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _practiceNow,
                  icon:
                      const Icon(Icons.play_arrow_rounded, color: Colors.white),
                  label: const Text('Practice Now'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    textStyle:
                        AppTextStyles.buttonTextSmall.copyWith(fontSize: 15),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => setState(() => _showGenerateForm = true),
                child: Text(
                  'Generate new $_typeLabel',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary),
                ),
              ),
            ),
          ],

          // ── Generate form ────────────────────────────────────────────────
          if (showForm) ...[
            // Back out to the existing set rather than losing it behind a
            // dismiss-and-reopen.
            if (widget.hasExisting) ...[
              GestureDetector(
                onTap: () => setState(() => _showGenerateForm = false),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Row(
                    children: [
                      const Icon(Icons.arrow_back_rounded,
                          size: 16, color: AppColors.textSecondary),
                      const SizedBox(width: 4),
                      Text('Back',
                          style: AppTextStyles.bodySmall
                              .copyWith(color: AppColors.textSecondary)),
                    ],
                  ),
                ),
              ),
            ],

            // ── Count section ────────────────────────────────────────────────
            const Text('How many?', style: AppTextStyles.labelLarge),
            const SizedBox(height: 12),

            if (isFree) ...[
              _FreeCountBanner(
                typeLabel: _typeLabel,
                onUpgrade: () => _openPaywall(UpgradeReason.generic),
              ),
            ] else ...[
              _CountSlider(
                count: _count,
                min: 5,
                max: maxCount,
                planLabel: _planLabel(plan),
                planColor: _planColor(plan),
                onChanged: (v) => setState(() => _count = v),
              ),
            ],
            const SizedBox(height: 24),

            // ── Difficulty section ───────────────────────────────────────────
            const Text('Difficulty', style: AppTextStyles.labelLarge),
            const SizedBox(height: 10),
            _DifficultySelector(
              selected: _difficulty,
              planTier: plan,
              onSelect: (d) => setState(() => _difficulty = d),
              onUpgradeRequired: () =>
                  _openPaywall(UpgradeReason.difficultyLocked),
            ),

            // ── USMLE mode (MCQ only) ────────────────────────────────────────
            if (widget.type == StudySetType.mcq) ...[
              const SizedBox(height: 20),
              _UsmleToggle(
                value: _usmleMode,
                isPremium: plan == PlanTier.premium,
                onChanged: (v) => setState(() => _usmleMode = v),
                onUpgradeRequired: () => _openPaywall(UpgradeReason.usmleMode),
              ),
            ],

            const SizedBox(height: 28),

            // ── Generate button ──────────────────────────────────────────────
            ExamSaverButton(
              label:
                  'Generate ${isFree ? 5 : _count} ${_itemLabel(isFree ? 5 : _count)}',
              onTap: _generate,
            ),
          ],
        ],
      ),
    );
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _FreeCountBanner extends StatelessWidget {
  final String typeLabel;
  final VoidCallback onUpgrade;

  const _FreeCountBanner({required this.typeLabel, required this.onUpgrade});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.surfaceVariant,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Center(
              child: Text(
                '5',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('5 $typeLabel (Free)', style: AppTextStyles.labelLarge),
                const SizedBox(height: 2),
                const Text(
                  'Upgrade to choose 5–50 (Standard) or 5–100 (Premium)',
                  style: AppTextStyles.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onUpgrade,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Upgrade',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountSlider extends StatelessWidget {
  final int count;
  final int min;
  final int max;
  final String planLabel;
  final Color planColor;
  final ValueChanged<int> onChanged;

  const _CountSlider({
    required this.count,
    required this.min,
    required this.max,
    required this.planLabel,
    required this.planColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          // Big count display
          Text(
            '$count',
            style: const TextStyle(
              fontFamily: AppTextStyles.bodyFont,
              fontSize: 48,
              fontWeight: FontWeight.w800,
              color: AppColors.primary,
              height: 1,
            ),
          ),
          const SizedBox(height: 8),
          // Slider
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: AppColors.primary,
              inactiveTrackColor: AppColors.surfaceVariant,
              thumbColor: AppColors.primary,
              overlayColor: AppColors.primary.withValues(alpha: 0.12),
              trackHeight: 4,
            ),
            child: Slider(
              value: count.toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: max - min,
              onChanged: (v) => onChanged(v.round()),
            ),
          ),
          // Range labels
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('$min', style: AppTextStyles.bodySmall),
              Text(
                '$planLabel plan · max $max',
                style: AppTextStyles.bodySmall
                    .copyWith(color: planColor, fontWeight: FontWeight.w600),
              ),
              Text('$max', style: AppTextStyles.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}

class _DifficultySelector extends StatelessWidget {
  final String selected;
  final PlanTier planTier;
  final ValueChanged<String> onSelect;
  final VoidCallback onUpgradeRequired;

  const _DifficultySelector({
    required this.selected,
    required this.planTier,
    required this.onSelect,
    required this.onUpgradeRequired,
  });

  static const _difficulties = [
    ('basic', 'Basic'),
    ('easy', 'Easy'),
    ('medium', 'Medium'),
    ('hard', 'Hard'),
  ];

  bool _isLocked(String diff) => diff != 'basic' && planTier == PlanTier.free;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: _difficulties.map((entry) {
        final (value, label) = entry;
        final isSelected = selected == value;
        final locked = _isLocked(value);
        return Expanded(
          child: GestureDetector(
            onTap: () {
              if (locked) {
                onUpgradeRequired();
              } else {
                onSelect(value);
              }
            },
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: isSelected
                    ? AppColors.primary
                    : locked
                        ? AppColors.surfaceVariant
                        : AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isSelected ? AppColors.primary : AppColors.border,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (locked)
                    const Icon(Icons.lock_rounded,
                        size: 12, color: AppColors.textMuted),
                  Text(
                    label,
                    style: AppTextStyles.labelSmall.copyWith(
                      color: isSelected
                          ? Colors.white
                          : locked
                              ? AppColors.textMuted
                              : AppColors.textPrimary,
                      fontSize: 11,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _UsmleToggle extends StatelessWidget {
  final bool value;
  final bool isPremium;
  final ValueChanged<bool> onChanged;
  final VoidCallback onUpgradeRequired;

  const _UsmleToggle({
    required this.value,
    required this.isPremium,
    required this.onChanged,
    required this.onUpgradeRequired,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isPremium ? null : onUpgradeRequired,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: value ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.medical_services_rounded,
                  color: AppColors.gold, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('USMLE / Clinical Mode',
                          style: AppTextStyles.labelLarge),
                      const SizedBox(width: 6),
                      if (!isPremium)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.gold.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text('Premium',
                              style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.gold)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Clinical case vignette–style questions',
                    style: AppTextStyles.bodySmall,
                  ),
                ],
              ),
            ),
            if (isPremium)
              Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: AppColors.primary,
              )
            else
              const Icon(Icons.lock_rounded,
                  size: 18, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}
