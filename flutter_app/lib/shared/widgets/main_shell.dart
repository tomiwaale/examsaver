import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_colors.dart';
import '../../core/router/app_router.dart';
import '../../features/social/providers/share_provider.dart';
import '../../features/widget/utils/widget_prompt_guard.dart';
import '../../core/theme/app_text_styles.dart';
import 'offline_banner.dart';

class MainShell extends ConsumerStatefulWidget {
  final Widget child;
  const MainShell({super.key, required this.child});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  DateTime? _lastBackPress;

  @override
  void initState() {
    super.initState();
    // Fires at most once per cold start; the guard itself re-checks whether
    // this is actually warranted (streak, dismissal, already-pinned).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeShowAddWidgetPrompt(context);
    });
  }

  int _selectedIndex(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    if (location.startsWith(AppRoutes.home)) return 0;
    if (location.startsWith(AppRoutes.materials)) return 1;
    if (location.startsWith(AppRoutes.practice)) return 2;
    if (location.startsWith(AppRoutes.social)) return 3;
    if (location.startsWith(AppRoutes.profile)) return 4;
    return 0;
  }

  void _onPopInvoked(bool didPop) {
    if (didPop) return;
    final now = DateTime.now();
    if (_lastBackPress != null &&
        now.difference(_lastBackPress!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPress = now;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Press back again to exit'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final idx = _selectedIndex(context);
    final socialBadgeCount = ref.watch(socialBadgeCountProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => _onPopInvoked(didPop),
      child: Scaffold(
        // Flutter paints text into a <canvas>, so on web the browser has
        // nothing to select and no Text outside a TextField is copyable
        // unless a SelectionArea claims it. This sits inside the Navigator on
        // purpose — SelectableRegion needs an Overlay ancestor for its handles
        // and copy toolbar, which MaterialApp.builder cannot provide.
        // The offline strip sits under the content and above the tab bar: low
        // enough not to displace any screen's own header, high enough to be
        // read without hunting for it.
        body: Column(
          children: [
            Expanded(
              child: kIsWeb ? SelectionArea(child: widget.child) : widget.child,
            ),
            const OfflineBanner(),
          ],
        ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          boxShadow: [
            BoxShadow(
              color: AppColors.textPrimary.withValues(alpha: 0.06),
              blurRadius: 16,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _NavItem(
                  icon: Icons.home_rounded,
                  label: 'HOME',
                  selected: idx == 0,
                  onTap: () => context.go(AppRoutes.home),
                ),
                _NavItem(
                  icon: Icons.menu_book_rounded,
                  label: 'MATERIALS',
                  selected: idx == 1,
                  onTap: () => context.go(AppRoutes.materials),
                ),
                _NavItem(
                  icon: Icons.psychology_rounded,
                  label: 'PRACTICE',
                  selected: idx == 2,
                  onTap: () => context.go(AppRoutes.practice),
                ),
                _NavItem(
                  icon: Icons.people_rounded,
                  label: 'SOCIAL',
                  selected: idx == 3,
                  badgeCount: socialBadgeCount,
                  onTap: () => context.go(AppRoutes.social),
                ),
                _NavItem(
                  icon: Icons.person_rounded,
                  label: 'PROFILE',
                  selected: idx == 4,
                  onTap: () => context.go(AppRoutes.profile),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final int badgeCount;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    this.badgeCount = 0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.primary : AppColors.textMuted;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.all(6),
              decoration: selected
                  ? BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    )
                  : null,
              child: badgeCount > 0
                  ? Badge.count(
                      count: badgeCount,
                      child: Icon(icon, color: color, size: 22),
                    )
                  : Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontFamily: AppTextStyles.bodyFont,
                fontSize: 9,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: color,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
