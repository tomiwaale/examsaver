/// Where the student is in the clerking.
///
/// Deliberately not a percentage. Any number here would be a running score, and
/// a running score is the answer key — a student who sees it stall knows the
/// last question earned nothing and can fish for the one that does.
library;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/case_models.dart';

class PhaseRail extends StatelessWidget {
  final int index;
  const PhaseRail({super.key, required this.index});

  /// Only the clerking phases. Presentation, viva and report have their own
  /// screens and would make the rail read as further away than it is.
  static const _visible = 13;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        color: AppColors.background,
        child: Row(
          children: [
            for (var i = 0; i < _visible; i++) ...[
              if (i > 0) const SizedBox(width: 3),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: i < index
                        ? AppColors.accent
                        : i == index
                            ? AppColors.primary
                            : AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ],
        ),
      );

  static String labelFor(int index) {
    const phases = CaseSession.phases;
    return index >= 0 && index < phases.length ? phases[index] : '';
  }
}
