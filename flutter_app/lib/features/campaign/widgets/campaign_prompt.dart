/// The weekly draw, as an interruption rather than a permanent fixture.
///
/// This used to be a card pinned under the momentum strip on Home. It was
/// always there, said the same thing on most days, and crowded the one screen
/// that has to stay readable. It is now two surfaces instead:
///
///   - [CampaignDrawPrompt], a sheet that appears only when the user's
///     standing in the draw actually changes;
///   - a permanent row in Profile, for anyone who wants to look it up.
///
/// The rule for the sheet is deliberately strict. An interruption has to earn
/// itself by carrying news: becoming eligible, losing eligibility, winning and
/// entering cooldown. A user whose position has not moved since the last time
/// they were told sees nothing at all, however many weeks pass.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/campaign_status.dart';
import '../providers/campaign_provider.dart';
import 'campaign_copy.dart';

/// Remembers the last standing a user was actually told about.
///
/// Keyed per user: a shared device must not let one account's history silence
/// the other's first look at the draw.
class CampaignPromptSeen {
  static const _prefix = 'campaign_prompt_seen_v1_';

  /// What we compare against. Deliberately *not* the week number — including
  /// it would turn "when something changes" back into "every week", which is
  /// the noise this replaced.
  static String signature(CampaignStatus status) =>
      status.blockedReason?.name ?? 'eligible';

  /// Whether this standing is worth interrupting someone for.
  ///
  /// Pure and public so the rule can be tested without a navigator. The whole
  /// value of this feature is what it *declines* to show, and that is not
  /// something you can see by looking at a sheet that did not open.
  static bool shouldPrompt({
    required CampaignStatus status,
    required String? lastSeen,
  }) {
    // Nothing to say outside a running campaign.
    if (!status.active) return false;

    // A banned account cannot act on any of this. Telling them repeatedly is
    // just rubbing it in; the Profile row still explains it if they look.
    if (status.blockedReason == CampaignBlock.banned) return false;

    // Unchanged since we last told them. A new week is not news on its own —
    // only a change in where they stand is.
    return lastSeen != signature(status);
  }

  static Future<String?> lastSeen(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('$_prefix$userId');
    } catch (_) {
      // Unreadable preferences must not spawn a prompt on every single open.
      // Claiming we have already shown it is the quieter failure.
      return null;
    }
  }

  static Future<void> remember(String userId, String signature) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefix$userId', signature);
    } catch (_) {
      // Worst case the user sees the same sheet twice; not worth failing on.
    }
  }
}

/// Invisible. Watches the user's campaign standing and opens the sheet when it
/// changes. Drop it anywhere in the Home tree.
class CampaignDrawPrompt extends ConsumerStatefulWidget {
  const CampaignDrawPrompt({super.key});

  @override
  ConsumerState<CampaignDrawPrompt> createState() => _CampaignDrawPromptState();
}

class _CampaignDrawPromptState extends ConsumerState<CampaignDrawPrompt> {
  /// At most one prompt per time Home is built, whatever the provider does.
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    // valueOrNull, not value: the campaign provider sequences behind home
    // stats, which legitimately fail offline. A throw here would crash Home.
    final status = ref.watch(campaignStatusProvider).valueOrNull;
    final userId = ref.watch(currentUserProvider)?.id;

    if (!_handled && status != null && userId != null) {
      _handled = true;
      // After the frame: Home is still building, and a sheet needs a settled
      // navigator to attach to.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybePrompt(userId, status);
      });
    }

    return const SizedBox.shrink();
  }

  Future<void> _maybePrompt(String userId, CampaignStatus status) async {
    final seen = await CampaignPromptSeen.lastSeen(userId);
    if (!CampaignPromptSeen.shouldPrompt(status: status, lastSeen: seen)) {
      return;
    }
    final signature = CampaignPromptSeen.signature(status);

    // Record before showing, not after. If the user backgrounds the app on top
    // of the sheet we would otherwise show the same news again next open.
    await CampaignPromptSeen.remember(userId, signature);

    if (!mounted) return;
    await showCampaignSheet(context, status);
  }
}

/// The sheet itself. Also reachable from Profile, where it is opened directly
/// rather than by a change in standing.
Future<void> showCampaignSheet(
  BuildContext context,
  CampaignStatus status,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CampaignSheet(status: status),
  );
}

class _CampaignSheet extends StatelessWidget {
  final CampaignStatus status;

  const _CampaignSheet({required this.status});

  @override
  Widget build(BuildContext context) {
    final copy = CampaignCopy.of(status);
    final prizes = status.prizes;

    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: copy.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(copy.icon, size: 22, color: copy.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    copy.title,
                    style: AppTextStyles.headingSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              copy.body,
              style: AppTextStyles.bodyMedium.copyWith(
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      'Not now',
                      style: AppTextStyles.labelLarge.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () {
                      Navigator.of(context).pop();
                      context.push(copy.route);
                    },
                    child: Text(
                      // The paywall case is the only one asking for money, so
                      // it is the only one that says so.
                      status.blockedReason == CampaignBlock.plan
                          ? 'See plans'
                          : 'View the draw',
                      style: AppTextStyles.labelLarge.copyWith(
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                '${prizes.money(prizes.totalPool)} weekly · ends 29 Nov',
                style: AppTextStyles.caption.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
