import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/offline/connectivity.dart';
import '../../../core/offline/offline_access.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/router/app_router.dart';
import '../../../core/services/app_update_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/push_permission.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../practice/services/library_sync.dart';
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
          const _OfflineStudySection(),
          const SizedBox(height: 24),
          const _SectionHeader('About'),
          _ActionTile(
            label: 'Send Feedback',
            icon: Icons.chat_bubble_outline_rounded,
            onTap: () => context.push(AppRoutes.feedback),
          ),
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
          _ActionTile(label: 'App Version', icon: Icons.info_outline_rounded, onTap: () {}, trailing: AppUpdateService.displayVersion),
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

  /// Switching push on has to clear the platform gate before the preference
  /// means anything — saving `push_enabled: true` against a browser that never
  /// granted permission just promises notifications that can't arrive.
  Future<void> _setPushEnabled(WidgetRef ref, bool enabled) async {
    if (!enabled) {
      _save(ref, prefs.copyWith(pushEnabled: false));
      return;
    }

    if (await NotificationService.pushPermission() == PushPermission.prompt) {
      await NotificationService.requestPermission();
    }
    if (await NotificationService.pushPermission() == PushPermission.granted) {
      await NotificationService.registerToken();
    }

    ref.invalidate(pushPermissionProvider);
    _save(ref, prefs.copyWith(pushEnabled: true));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final permission = ref.watch(pushPermissionProvider).valueOrNull;
    // Treat "unsupported" as blocked too: on iOS the site has to be added to
    // the Home Screen before notifications exist at all, and the help text
    // says so.
    final blocked = permission == PushPermission.denied ||
        permission == PushPermission.unsupported;
    final pushOn = prefs.pushEnabled && !blocked;

    return Column(
      children: [
        if (blocked) const _PushBlockedNotice(),
        _ToggleTile(
          label: 'Push Notifications',
          subtitle: 'Enable all app notifications',
          value: pushOn,
          enabled: !blocked,
          onChanged: (v) => _setPushEnabled(ref, v),
        ),
        _ToggleTile(
          label: 'Daily Reminder',
          subtitle: 'Remind me to study every day',
          value: prefs.dailyReminder && pushOn,
          enabled: pushOn,
          onChanged: (v) => _save(ref, prefs.copyWith(dailyReminder: v)),
        ),
        _ToggleTile(
          label: 'Streak Alerts',
          subtitle: 'Alert when streak is at risk',
          value: prefs.streakAlerts && pushOn,
          enabled: pushOn,
          onChanged: (v) => _save(ref, prefs.copyWith(streakAlerts: v)),
        ),
        _ToggleTile(
          label: 'Review Reminders',
          subtitle: 'Notify me when flashcards are due for review',
          value: prefs.reviewReminders && pushOn,
          enabled: pushOn,
          onChanged: (v) => _save(ref, prefs.copyWith(reviewReminders: v)),
        ),
        _ToggleTile(
          label: 'Friend Activity',
          subtitle: 'See when friends complete activities',
          value: prefs.friendActivity && pushOn,
          enabled: pushOn,
          onChanged: (v) => _save(ref, prefs.copyWith(friendActivity: v)),
        ),
      ],
    );
  }
}

/// Shown when the browser or OS is blocking us. The app can't re-prompt once
/// a site has been denied, so the only way out is telling the user exactly
/// where the setting lives.
class _PushBlockedNotice extends ConsumerStatefulWidget {
  const _PushBlockedNotice();

  @override
  ConsumerState<_PushBlockedNotice> createState() => _PushBlockedNoticeState();
}

class _PushBlockedNoticeState extends ConsumerState<_PushBlockedNotice> {
  bool _checking = false;

  Future<void> _recheck() async {
    setState(() => _checking = true);
    try {
      final permission = await NotificationService.pushPermission();
      if (permission == PushPermission.granted) {
        // The browser reports the new answer immediately, but the push token
        // is only obtainable once allowed — register it now so they don't have
        // to sign out and back in.
        await NotificationService.registerToken();
      }
      ref.invalidate(pushPermissionProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(permission == PushPermission.granted
              ? 'Notifications are on — you\'re all set.'
              : 'Still blocked. Follow the steps above, then try again.'),
          backgroundColor: permission == PushPermission.granted
              ? AppColors.success
              : AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final help = NotificationService.permissionHelp();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.notifications_off_rounded,
                  color: AppColors.warning, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(help.title, style: AppTextStyles.labelLarge),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < help.steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 20,
                    child: Text('${i + 1}.',
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary)),
                  ),
                  Expanded(
                    child: Text(help.steps[i],
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (help.canOpenSettings)
                const TextButton(
                  onPressed: NotificationService.openSystemSettings,
                  child: Text('Open settings'),
                ),
              TextButton(
                onPressed: _checking ? null : _recheck,
                child: Text(_checking ? 'Checking…' : 'I\'ve allowed it'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Shared widgets ────────────────────────────────────────────────────────────

/// What the device is holding for offline study, and the two controls worth
/// giving the user over it.
///
/// Hidden entirely on plans without offline access — there is nothing stored to
/// report, and a permanently empty panel would read as something broken rather
/// than something unavailable.
class _OfflineStudySection extends StatefulWidget {
  const _OfflineStudySection();

  @override
  State<_OfflineStudySection> createState() => _OfflineStudySectionState();
}

class _OfflineStudySectionState extends State<_OfflineStudySection> {
  bool _updating = false;

  Future<void> _updateNow() async {
    setState(() => _updating = true);
    await LibrarySync.run(force: true);
    if (mounted) setState(() => _updating = false);
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear downloaded library?'),
        content: const Text(
          'Your quizzes, flashcards and documents stay in your account — they '
          "just won't be available offline until you download them again.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await OfflineStore.clearContent();
    // Pins too: the user asked for this to be gone, and leaving them set would
    // have the next sync download it all straight back.
    await OfflineStore.clearPins();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Downloaded library cleared'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(
          [OfflineAccess.notifier, ConnectivityService.isOnline]),
      builder: (context, _) {
        if (!OfflineAccess.enabled) return const SizedBox.shrink();

        final counts = OfflineStore.counts;
        final syncedAt = LibrarySync.lastSyncedAt;
        final online = ConnectivityService.isOnline.value;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 24),
            const _SectionHeader('Offline Study'),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 10),
              child: Text(
                counts.sets == 0 && counts.documents == 0
                    ? 'Nothing downloaded yet.'
                    : '${counts.sets} ${counts.sets == 1 ? 'set' : 'sets'} downloaded'
                        '${counts.reviews > 0 ? ' · ${counts.reviews} cards scheduled' : ''}'
                        '${counts.documents > 0 ? '\n${counts.documents} ${counts.documents == 1 ? 'document' : 'documents'} kept · ${_formatBytes(counts.textBytes)}' : ''}'
                        '${syncedAt != null ? '\nUpdated ${timeago.format(syncedAt)}' : ''}',
                style: AppTextStyles.caption,
              ),
            ),
            _ActionTile(
              label: _updating ? 'Updating…' : 'Update now',
              icon: Icons.sync_rounded,
              // Nothing to sync from with no connection, and a tap that
              // silently does nothing is worse than one that is plainly off.
              onTap: (_updating || !online) ? null : _updateNow,
              trailing: online ? null : 'Offline',
            ),
            if (counts.sets > 0 || counts.documents > 0)
              _ActionTile(
                label: 'Clear downloaded library',
                icon: Icons.delete_outline_rounded,
                onTap: _clear,
              ),
          ],
        );
      },
    );
  }
}

/// Bytes as something a person reads at a glance. Document text is the only
/// part of the cache big enough to be worth showing a size for.
String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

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

  /// Null renders the tile inert — ListTile drops the ripple, which is the
  /// honest treatment for an action that cannot run right now.
  final VoidCallback? onTap;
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
