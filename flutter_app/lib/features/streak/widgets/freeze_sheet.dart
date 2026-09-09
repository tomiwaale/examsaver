import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/local_date.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../providers/freeze_provider.dart';

// ── Entry point ───────────────────────────────────────────────────────────────

Future<void> showFreezeSheet({
  required BuildContext context,
  required WidgetRef ref,
  required int streak,
  required bool studiedToday,
}) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _FreezeSheet(streak: streak, studiedToday: studiedToday),
  );
}

// ── Sheet ─────────────────────────────────────────────────────────────────────

class _FreezeSheet extends ConsumerStatefulWidget {
  final int streak;
  final bool studiedToday;

  const _FreezeSheet({required this.streak, required this.studiedToday});

  @override
  ConsumerState<_FreezeSheet> createState() => _FreezeSheetState();
}

class _FreezeSheetState extends ConsumerState<_FreezeSheet>
    with TickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final AnimationController _activateCtrl;
  late final Animation<double> _pulse;
  late final Animation<double> _activateFlash;
  late final Animation<double> _activateScale;

  bool _activating = false;
  bool _justActivated = false;

  bool get _streakAtRisk => widget.streak > 0 && !widget.studiedToday;

  @override
  void initState() {
    super.initState();

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _activateCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );

    _pulse = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );

    _activateFlash = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
          parent: _activateCtrl,
          curve: const Interval(0.0, 0.4, curve: Curves.easeOut)),
    );

    _activateScale = TweenSequence([
      TweenSequenceItem(
          tween: Tween(begin: 1.0, end: 1.2)
              .chain(CurveTween(curve: Curves.easeOut)),
          weight: 40),
      TweenSequenceItem(
          tween: Tween(begin: 1.2, end: 0.92)
              .chain(CurveTween(curve: Curves.easeIn)),
          weight: 30),
      TweenSequenceItem(
          tween: Tween(begin: 0.92, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOut)),
          weight: 30),
    ]).animate(_activateCtrl);

    // Pulse when streak is at risk and not yet frozen
    if (_streakAtRisk) {
      _pulseCtrl.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _activateCtrl.dispose();
    super.dispose();
  }

  /// Server's answer for the freeze just activated, used for the confirmation
  /// copy and the optimistic state before the provider refetches.
  FreezeResult? _activated;

  Future<void> _activate(FreezeState freeze) async {
    if (!freeze.canActivate || _activating) return;

    // Plan gate
    if (!mounted) return;
    final allowed = await UpgradeGuard.checkStreakFreeze(context, ref);
    if (!allowed || !mounted) return;

    setState(() => _activating = true);

    try {
      // Play activation animation
      await HapticService.freezeActivated();
      _pulseCtrl.stop();
      await _activateCtrl.forward();

      final result = await activateFreeze(ref);

      if (mounted) {
        setState(() {
          _activated = result;
          _justActivated = true;
          _activating = false;
        });
      }
    } on StreakNotProtectableException catch (e) {
      // The gap is too wide to bridge — no freeze was spent.
      if (mounted) {
        setState(() => _activating = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString()),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _activating = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e,
                context: 'activate-freeze', action: 'activate your freeze')),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final freezeAsync = ref.watch(freezeStateProvider);

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 32),
      child: SafeArea(
        top: false,
        child: freezeAsync.when(
          loading: () => const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
          error: (e, _) => SizedBox(
            height: 200,
            child: Center(
              child: Text('Error loading freeze status',
                  style: AppTextStyles.bodyMedium
                      .copyWith(color: AppColors.error)),
            ),
          ),
          data: (freeze) {
            final effectiveFreeze =
                _justActivated ? _activatedState(freeze) : freeze;
            return _buildContent(effectiveFreeze);
          },
        ),
      ),
    );
  }

  // After activation, show the protected state immediately without waiting
  // for the provider refetch. The server tells us which day it covered.
  FreezeState _activatedState(FreezeState f) => FreezeState(
        freezesTotal: f.freezesTotal,
        freezesUsed:
            _activated?.alreadyActive == true ? f.freezesUsed : f.freezesUsed + 1,
        protectedDay: _activated?.protectedDay ?? dateOnly(DateTime.now()),
      );

  Widget _buildContent(FreezeState freeze) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Handle
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 28),

        // Animated shield
        AnimatedBuilder(
          animation: Listenable.merge([_pulse, _activateCtrl]),
          builder: (_, child) {
            final scale = _activating
                ? _activateScale.value
                : (_streakAtRisk && !freeze.isFrozen ? _pulse.value : 1.0);
            final flashOpacity = _activating ? _activateFlash.value : 0.0;
            return Transform.scale(
              scale: scale,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  _ShieldWidget(freeze: freeze),
                  // White flash overlay on activation
                  if (flashOpacity > 0)
                    Positioned.fill(
                      child: Opacity(
                        opacity: flashOpacity * 0.6,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),

        const SizedBox(height: 24),

        // Title + description
        _buildStateText(freeze),

        const SizedBox(height: 28),

        // Action button
        _buildAction(freeze),
      ],
    );
  }

  Widget _buildStateText(FreezeState freeze) {
    if (freeze.isLocked) {
      return Column(
        children: [
          const Text('Streak Freeze', style: AppTextStyles.headingMedium),
          const SizedBox(height: 8),
          Text(
            'Streak freezes are available on Standard and Premium plans. '
            'Miss a day and your streak is automatically protected.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    if (freeze.isFrozen) {
      final tomorrow = freeze.protectsTomorrow;
      final restored = _activated?.restoredStreak;
      return Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.verified_rounded,
                  color: AppColors.info, size: 20),
              const SizedBox(width: 8),
              Text(
                tomorrow ? 'Streak Protected Tomorrow' : 'Streak Protected',
                style:
                    AppTextStyles.headingMedium.copyWith(color: AppColors.info),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            restored != null
                ? 'Your $restored-day streak is back. The day you missed is '
                    'covered — study today to keep it growing.'
                : tomorrow
                    ? 'You\'ve already studied today, so this freeze covers '
                        'tomorrow. Miss it and your streak still stands.'
                    : 'Your streak is safe even if you miss today. '
                        'See you tomorrow — keep that streak alive!',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          _FreezeCountRow(
            used: freeze.freezesUsed,
            total: freeze.freezesTotal,
          ),
        ],
      );
    }

    if (!freeze.hasFreeze) {
      // No freezes remaining
      final now = DateTime.now();
      final nextMonth = DateTime(now.year, now.month + 1, 1);
      final months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec'
      ];
      final resetLabel = '${months[nextMonth.month - 1]} 1';
      return Column(
        children: [
          const Text('Out of Freezes', style: AppTextStyles.headingMedium),
          const SizedBox(height: 8),
          Text(
            "You've used all ${freeze.freezesTotal} freeze${freeze.freezesTotal == 1 ? '' : 's'} "
            'this month. Your balance resets on $resetLabel.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          _FreezeCountRow(used: freeze.freezesUsed, total: freeze.freezesTotal),
        ],
      );
    }

    // Has freeze, not yet activated
    if (_streakAtRisk) {
      return Column(
        children: [
          Text(
            'Your ${widget.streak}-day streak is at risk!',
            style:
                AppTextStyles.headingMedium.copyWith(color: AppColors.warning),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'You haven\'t studied today. Activate your freeze now '
            'so your streak survives the night.',
            style: AppTextStyles.bodyMedium
                .copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          _FreezeCountRow(used: freeze.freezesUsed, total: freeze.freezesTotal),
        ],
      );
    }

    return Column(
      children: [
        Text(
          'Streak Freeze Ready',
          style: AppTextStyles.headingMedium.copyWith(color: AppColors.info),
        ),
        const SizedBox(height: 8),
        Text(
          freeze.isUnlimited
              ? 'Your plan includes unlimited freezes this month. Activate one before midnight if you know you\'ll miss today.'
              : 'You have ${freeze.freezesRemaining} freeze${freeze.freezesRemaining == 1 ? '' : 's'} '
                  'left this month. Activate before midnight if you know you\'ll miss today.',
          style:
              AppTextStyles.bodyMedium.copyWith(color: AppColors.textSecondary),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        _FreezeCountRow(used: freeze.freezesUsed, total: freeze.freezesTotal),
      ],
    );
  }

  Widget _buildAction(FreezeState freeze) {
    if (freeze.isLocked) {
      return ExamSaverButton(
        label: 'Upgrade to Unlock Freezes',
        icon: Icons.workspace_premium,
        onTap: () async {
          await UpgradeGuard.checkStreakFreeze(context, ref);
        },
      );
    }

    if (freeze.isFrozen) {
      return ExamSaverButton(
        label: 'Got it',
        variant: ExamSaverButtonVariant.outline,
        onTap: () => Navigator.of(context).pop(),
      );
    }

    if (!freeze.hasFreeze) {
      return ExamSaverButton(
        label: 'Close',
        variant: ExamSaverButtonVariant.outline,
        onTap: () => Navigator.of(context).pop(),
      );
    }

    // Can activate
    return Column(
      children: [
        ExamSaverButton(
          label: _streakAtRisk
              ? 'Protect My Streak Now'
              : 'Activate Freeze for Today',
          icon: Icons.shield_rounded,
          loading: _activating,
          onTap: _activating ? null : () => _activate(freeze),
        ),
        if (!_streakAtRisk) ...[
          const SizedBox(height: 10),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'Save it for when I really need it',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
      ],
    );
  }
}

// ── Shield widget ─────────────────────────────────────────────────────────────

class _ShieldWidget extends StatelessWidget {
  final FreezeState freeze;

  const _ShieldWidget({required this.freeze});

  Color get _primaryColor {
    if (freeze.isLocked) return AppColors.textMuted;
    if (freeze.isFrozen) return AppColors.info;
    if (!freeze.hasFreeze) return AppColors.textMuted;
    return AppColors.primary;
  }

  Color get _secondaryColor {
    if (freeze.isLocked) return const Color(0xFF9CA3AF);
    if (freeze.isFrozen) return const Color(0xFF0EA5E9);
    if (!freeze.hasFreeze) return const Color(0xFF9CA3AF);
    return AppColors.primaryLight;
  }

  @override
  Widget build(BuildContext context) {
    final primary = _primaryColor;
    final secondary = _secondaryColor;

    return SizedBox(
      width: 140,
      height: 156,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Shield body
          CustomPaint(
            size: const Size(140, 156),
            painter: _ShieldPainter(
              primaryColor: primary,
              secondaryColor: secondary,
              isActive: freeze.isFrozen,
              isEmpty: !freeze.hasFreeze && !freeze.isFrozen,
            ),
          ),
          // Inner content
          Positioned(
            top: 36,
            child: Column(
              children: [
                Icon(
                  freeze.isFrozen
                      ? Icons.check_rounded
                      : freeze.isLocked
                          ? Icons.lock_rounded
                          : !freeze.hasFreeze
                              ? Icons.shield_outlined
                              : Icons.shield_rounded,
                  color: Colors.white,
                  size: 36,
                ),
                const SizedBox(height: 4),
                if (!freeze.isLocked && !freeze.isFrozen)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      freeze.isUnlimited
                          ? '∞'
                          : freeze.hasFreeze
                              ? '×${freeze.freezesRemaining}'
                              : '0',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                      ),
                    ),
                  ),
                if (freeze.isFrozen)
                  Text(
                    'Active',
                    style: AppTextStyles.labelMedium.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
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

class _ShieldPainter extends CustomPainter {
  final Color primaryColor;
  final Color secondaryColor;
  final bool isActive;
  final bool isEmpty;

  const _ShieldPainter({
    required this.primaryColor,
    required this.secondaryColor,
    required this.isActive,
    required this.isEmpty,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final path = Path()
      ..moveTo(w * 0.5, 0)
      ..lineTo(w * 0.97, h * 0.12)
      ..lineTo(w * 0.97, h * 0.50)
      ..quadraticBezierTo(w * 0.97, h * 0.82, w * 0.5, h)
      ..quadraticBezierTo(w * 0.03, h * 0.82, w * 0.03, h * 0.50)
      ..lineTo(w * 0.03, h * 0.12)
      ..close();

    // Shadow
    final shadowPaint = Paint()
      ..color = primaryColor.withValues(alpha: isEmpty ? 0.08 : 0.3)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
    canvas.drawPath(path.shift(const Offset(0, 6)), shadowPaint);

    // Gradient fill
    final gradient = LinearGradient(
      colors: isEmpty
          ? [
              const Color(0xFFE5E7EB),
              const Color(0xFFD1D5DB),
            ]
          : [secondaryColor, primaryColor],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    ).createShader(Rect.fromLTWH(0, 0, w, h));

    final fillPaint = Paint()..shader = gradient;
    canvas.drawPath(path, fillPaint);

    // Shine highlight (top-left arc)
    if (!isEmpty) {
      final shinePath = Path()
        ..moveTo(w * 0.12, h * 0.12)
        ..quadraticBezierTo(w * 0.38, h * 0.05, w * 0.5, h * 0.08)
        ..quadraticBezierTo(w * 0.62, h * 0.05, w * 0.88, h * 0.12)
        ..lineTo(w * 0.88, h * 0.30)
        ..quadraticBezierTo(w * 0.5, h * 0.22, w * 0.12, h * 0.30)
        ..close();

      final shinePaint = Paint()
        ..color = Colors.white.withValues(alpha: isActive ? 0.35 : 0.2)
        ..style = PaintingStyle.fill;
      canvas.save();
      canvas.clipPath(path);
      canvas.drawPath(shinePath, shinePaint);
      canvas.restore();
    }

    // Border
    final borderPaint = Paint()
      ..color = isEmpty
          ? const Color(0xFFD1D5DB)
          : primaryColor.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawPath(path, borderPaint);

    // Icy sparkles when active (frozen today)
    if (isActive) {
      _drawSparkles(canvas, size);
    }
  }

  void _drawSparkles(Canvas canvas, Size size) {
    final sparklePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..style = PaintingStyle.fill;

    final positions = [
      Offset(size.width * 0.2, size.height * 0.35),
      Offset(size.width * 0.78, size.height * 0.28),
      Offset(size.width * 0.65, size.height * 0.55),
      Offset(size.width * 0.3, size.height * 0.62),
    ];

    for (final pos in positions) {
      _drawStar(canvas, pos, 5, sparklePaint);
    }
  }

  void _drawStar(Canvas canvas, Offset center, double radius, Paint paint) {
    final path = Path();
    for (int i = 0; i < 4; i++) {
      final angle = i * pi / 2;
      final x = center.dx + radius * cos(angle);
      final y = center.dy + radius * sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
    canvas.drawCircle(center, radius * 0.3, paint);
  }

  @override
  bool shouldRepaint(_ShieldPainter old) =>
      old.primaryColor != primaryColor ||
      old.isActive != isActive ||
      old.isEmpty != isEmpty;
}

// ── Freeze count dots ─────────────────────────────────────────────────────────

class _FreezeCountRow extends StatelessWidget {
  final int used;
  final int total;

  const _FreezeCountRow({required this.used, required this.total});

  @override
  Widget build(BuildContext context) {
    if (total < 0) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.4),
                ),
              ),
              child: const Icon(Icons.all_inclusive_rounded,
                  color: Colors.white, size: 12),
            ),
            const SizedBox(width: 10),
            Text(
              used == 0
                  ? 'Unlimited this month'
                  : '$used used this month · unlimited remaining',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      );
    }

    final remaining = (total - used).clamp(0, total);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < total.clamp(0, 10); i++) ...[
            if (i > 0) const SizedBox(width: 6),
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: i < remaining
                    ? AppColors.primary
                    : AppColors.surfaceVariant,
                shape: BoxShape.circle,
                border: Border.all(
                  color: i < remaining
                      ? AppColors.primary.withValues(alpha: 0.4)
                      : AppColors.border,
                ),
              ),
              child: i < remaining
                  ? const Icon(Icons.shield_rounded,
                      color: Colors.white, size: 11)
                  : null,
            ),
          ],
          const SizedBox(width: 10),
          Text(
            '$remaining / $total this month',
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
