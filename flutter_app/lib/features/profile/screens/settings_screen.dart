import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../providers/notification_preferences_provider.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefsAsync = ref.watch(notificationPreferencesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const _SectionHeader('Notifications'),
          prefsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (_, __) => const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Could not load notification settings'),
            ),
            data: (prefs) => _NotificationToggles(prefs: prefs),
          ),
          const SizedBox(height: 24),
          const _SectionHeader('Account'),
          _ActionTile(
            label: 'Change Password',
            icon: Icons.lock_outline_rounded,
            onTap: () async {
              final email = ref.read(currentUserProvider)?.email;
              if (email == null || email.isEmpty) return;
              try {
                await ref.read(authProvider.notifier).sendPasswordReset(email);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Reset link sent — check your inbox.')),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text(friendlyError(e,
                            context: 'change-password',
                            action: 'send the reset link')),
                        backgroundColor: AppColors.error),
                  );
                }
              }
            },
          ),
          _ActionTile(
            label: 'Linked Accounts',
            icon: Icons.link_rounded,
            onTap: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Linked accounts coming soon.')),
            ),
          ),
          _ActionTile(
            label: 'Export Data',
            icon: Icons.download_rounded,
            onTap: () async {
              final allowed =
                  await UpgradeGuard.checkExport(context, ref);
              if (!allowed || !context.mounted) return;
              context.push(AppRoutes.export);
            },
          ),
          const SizedBox(height: 24),
          const _SectionHeader('About'),
          _ActionTile(
            label: 'Privacy Policy',
            icon: Icons.privacy_tip_outlined,
            onTap: () => launchUrl(
              Uri.parse(AppConstants.privacyPolicyUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
          _ActionTile(
            label: 'Terms of Service',
            icon: Icons.description_outlined,
            onTap: () => launchUrl(
              Uri.parse(AppConstants.termsOfServiceUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
          _ActionTile(label: 'App Version', icon: Icons.info_outline_rounded, onTap: () {}, trailing: '1.0.0'),
          const SizedBox(height: 24),
          const _SectionHeader('Danger Zone'),
          _DeleteAccountTile(),
        ],
      ),
    );
  }
}

// ── Notification toggles ──────────────────────────────────────────────────────

class _NotificationToggles extends ConsumerWidget {
  final NotificationPreferences prefs;
  const _NotificationToggles({required this.prefs});

  void _save(WidgetRef ref, NotificationPreferences updated) {
    ref.read(notificationPreferencesProvider.notifier).save(updated);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        _ToggleTile(
          label: 'Push Notifications',
          subtitle: 'Enable all app notifications',
          value: prefs.pushEnabled,
          onChanged: (v) => _save(ref, prefs.copyWith(pushEnabled: v)),
        ),
        _ToggleTile(
          label: 'Daily Reminder',
          subtitle: 'Remind me to study every day',
          value: prefs.dailyReminder && prefs.pushEnabled,
          enabled: prefs.pushEnabled,
          onChanged: (v) => _save(ref, prefs.copyWith(dailyReminder: v)),
        ),
        _ToggleTile(
          label: 'Streak Alerts',
          subtitle: 'Alert when streak is at risk',
          value: prefs.streakAlerts && prefs.pushEnabled,
          enabled: prefs.pushEnabled,
          onChanged: (v) => _save(ref, prefs.copyWith(streakAlerts: v)),
        ),
        _ToggleTile(
          label: 'Review Reminders',
          subtitle: 'Notify me when flashcards are due for review',
          value: prefs.reviewReminders && prefs.pushEnabled,
          enabled: prefs.pushEnabled,
          onChanged: (v) => _save(ref, prefs.copyWith(reviewReminders: v)),
        ),
        _ToggleTile(
          label: 'Friend Activity',
          subtitle: 'See when friends complete activities',
          value: prefs.friendActivity && prefs.pushEnabled,
          enabled: prefs.pushEnabled,
          onChanged: (v) => _save(ref, prefs.copyWith(friendActivity: v)),
        ),
      ],
    );
  }
}

// ── Shared widgets ────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 4),
      child: Text(title,
          style: AppTextStyles.overline
              .copyWith(color: AppColors.textSecondary)),
    );
  }
}

class _ToggleTile extends StatelessWidget {
  final String label;
  final String subtitle;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  const _ToggleTile({
    required this.label,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: AppTextStyles.labelLarge),
                  Text(subtitle,
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textMuted)),
                ],
              ),
            ),
            Switch(
              value: value,
              onChanged: enabled ? onChanged : null,
              activeTrackColor: AppColors.primary,
              activeThumbColor: Colors.white,
              inactiveThumbColor: Colors.white,
              inactiveTrackColor: AppColors.surfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _DeleteAccountTile extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _confirm(context, ref),
        tileColor: AppColors.error.withValues(alpha: 0.08),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: const Icon(Icons.delete_forever_rounded, color: AppColors.error, size: 22),
        title: Text('Delete Account', style: AppTextStyles.labelLarge.copyWith(color: AppColors.error)),
        trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.error, size: 20),
      ),
    );
  }

  Future<void> _confirm(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete account?'),
        content: const Text(
          'This will permanently delete your account and all your data. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    try {
      await ref.read(authProvider.notifier).deleteAccount();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(friendlyError(e,
                  context: 'delete-account', action: 'delete your account')),
              backgroundColor: AppColors.error),
        );
      }
    }
  }
}

class _ActionTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final String? trailing;
  const _ActionTile({required this.label, required this.icon, required this.onTap, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        tileColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: Icon(icon, color: AppColors.primary, size: 22),
        title: Text(label, style: AppTextStyles.labelLarge),
        trailing: trailing != null
            ? Text(trailing!, style: AppTextStyles.caption)
            : const Icon(Icons.chevron_right_rounded,
                color: AppColors.textMuted, size: 20),
      ),
    );
  }
}
