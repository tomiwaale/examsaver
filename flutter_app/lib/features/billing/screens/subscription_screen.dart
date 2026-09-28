import 'dart:async';
import 'dart:convert';
import 'dart:io' if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../models/subscription_model.dart';
import '../providers/iap_provider.dart';
import '../providers/subscription_provider.dart';
import '../services/iap_service.dart';
import 'paywall_screen.dart';

class SubscriptionScreen extends ConsumerStatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  ConsumerState<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends ConsumerState<SubscriptionScreen> {
  bool _cancelLoading = false;
  bool _restoreLoading = false;
  StreamSubscription<PurchaseResult>? _iapSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(subscriptionProvider.notifier).fetchStatus();
    });

    if (Platform.isAndroid) {
      _iapSub = ref
          .read(iapServiceProvider)
          .resultStream
          .listen(_handleIapResult);
    }
  }

  @override
  void dispose() {
    _iapSub?.cancel();
    super.dispose();
  }

  void _handleIapResult(PurchaseResult result) {
    if (!mounted) return;
    switch (result.status) {
      case PurchaseResultStatus.pending:
        setState(() => _restoreLoading = true);

      case PurchaseResultStatus.success:
        setState(() => _restoreLoading = false);
        ref.read(subscriptionProvider.notifier).refreshAfterPayment();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Subscription restored!'),
            backgroundColor: AppColors.success,
          ),
        );

      case PurchaseResultStatus.error:
        setState(() => _restoreLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.error ?? 'Restore failed. Please try again.'),
            backgroundColor: AppColors.error,
          ),
        );

      case PurchaseResultStatus.canceled:
        setState(() => _restoreLoading = false);
    }
  }

  Future<void> _handleRestore() async {
    if (_restoreLoading) return;
    setState(() => _restoreLoading = true);
    try {
      await ref.read(iapServiceProvider).restorePurchases();
      // Result arrives via _handleIapResult through the stream.
      // If there's nothing to restore, the stream won't fire — reset loading.
      await Future.delayed(const Duration(seconds: 5));
      if (mounted && _restoreLoading) {
        setState(() => _restoreLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No previous purchases found.')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _restoreLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e,
                context: 'restore-purchases',
                action: 'restore your purchases')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = ref.watch(subscriptionProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Subscription', style: AppTextStyles.headingSmall),
      ),
      body: sub.isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => ref.read(subscriptionProvider.notifier).fetchStatus(),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PlanCard(sub: sub),
                    const SizedBox(height: 16),
                    _UsageCard(sub: sub),
                    const SizedBox(height: 16),
                    if (!sub.isPremium) ...[
                      _UpgradePrompt(sub: sub),
                      const SizedBox(height: 16),
                    ],
                    if (sub.isPaid) ...[
                      const _ChangePlanCard(),
                      const SizedBox(height: 16),
                    ],
                    _LimitsCard(sub: sub),
                    const SizedBox(height: 16),
                    if (sub.isPaid) ...[
                      _BillingInfoCard(sub: sub),
                      const SizedBox(height: 16),
                      _CancelCard(
                        sub: sub,
                        isLoading: _cancelLoading,
                        onCancel: _handleCancel,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (Platform.isAndroid)
                      _RestoreCard(
                        isLoading: _restoreLoading,
                        onRestore: _handleRestore,
                      ),
                    const SizedBox(height: 40),
                  ],
                ),
              ),
            ),
    );
  }

  Future<void> _handleCancel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel subscription?'),
        content: const Text(
          "You'll keep access until your billing period ends. "
          'Your streak and study data will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep plan'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Cancel subscription'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _cancelLoading = true);
    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) return;

      final res = await BackendAuth.send(
        (token) => http.post(
          Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/cancel'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'reason': 'user_requested'}),
        ),
      );

      if (!mounted) return;

      if (res.statusCode == 200) {
        await ref.read(subscriptionProvider.notifier).fetchStatus();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Subscription cancelled. Access continues until period ends.'),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not cancel. Please try again or contact support.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _cancelLoading = false);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Plan card — shows current plan name, status badge, and renewal date
// ─────────────────────────────────────────────────────────────────────────────

class _PlanCard extends ConsumerWidget {
  final SubscriptionState sub;
  const _PlanCard({required this.sub});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: sub.isPaid ? AppColors.primaryGradient : null,
        color: sub.isPaid ? null : AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: sub.isPaid ? null : Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                sub.isPremium
                    ? Icons.workspace_premium
                    : sub.isStandard
                        ? Icons.star_rounded
                        : Icons.person_rounded,
                color: sub.isPaid ? Colors.white : AppColors.primary,
                size: 28,
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${sub.planDisplayName} Plan',
                    style: AppTextStyles.headingSmall.copyWith(
                      color: sub.isPaid ? Colors.white : AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  _StatusBadge(status: sub.planStatus, isPaid: sub.isPaid),
                ],
              ),
              const Spacer(),
              if (!sub.isPaid)
                GestureDetector(
                  onTap: () => _openPaywall(context, ref),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Upgrade',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (sub.isPaid && sub.currentPeriodEnd != null) ...[
            const SizedBox(height: 16),
            const Divider(color: Colors.white24, height: 1),
            const SizedBox(height: 14),
            Row(
              children: [
                _BillingDetail(
                  label: sub.planStatus == PlanStatus.cancelled
                      ? 'Access until'
                      : 'Next billing',
                  value: _BillingInfoCard.formatDate(sub.currentPeriodEnd!),
                  isPaid: true,
                ),
                if (sub.trialEndsAt != null) ...[
                  const SizedBox(width: 24),
                  _BillingDetail(
                    label: 'Trial ends',
                    value: _formatDate(sub.trialEndsAt!),
                    isPaid: true,
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _openPaywall(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        maxChildSize: 0.97,
        minChildSize: 0.6,
        builder: (_, __) => const ClipRRect(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          child: PaywallScreen(reason: UpgradeReason.generic),
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }
}

class _StatusBadge extends StatelessWidget {
  final PlanStatus status;
  final bool isPaid;
  const _StatusBadge({required this.status, required this.isPaid});

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = switch (status) {
      PlanStatus.active => ('Active', Colors.green.shade700, Colors.white),
      PlanStatus.trialing => ('Free trial', Colors.orange.shade700, Colors.white),
      PlanStatus.pastDue => ('Payment due', Colors.red.shade700, Colors.white),
      PlanStatus.cancelled => ('Cancelled', Colors.grey.shade600, Colors.white),
      PlanStatus.expired => ('Expired', Colors.grey.shade600, Colors.white),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isPaid ? Colors.white.withValues(alpha: 0.2) : bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: isPaid ? Colors.white : fg,
        ),
      ),
    );
  }
}

class _BillingDetail extends StatelessWidget {
  final String label;
  final String value;
  final bool isPaid;
  const _BillingDetail({required this.label, required this.value, required this.isPaid});

  @override
  Widget build(BuildContext context) {
    final textColor = isPaid ? Colors.white : AppColors.textPrimary;
    final mutedColor = isPaid ? Colors.white60 : AppColors.textMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: mutedColor)),
        const SizedBox(height: 2),
        Text(value,
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w700, color: textColor)),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Usage card — uploads used this month with progress bar
// ─────────────────────────────────────────────────────────────────────────────

class _UsageCard extends StatelessWidget {
  final SubscriptionState sub;
  const _UsageCard({required this.sub});

  @override
  Widget build(BuildContext context) {
    final uploadsLimit = sub.limits.uploadsPerMonth;
    final uploadsUsed = sub.usage.uploadsUsed;
    final uploadsProgress = uploadsLimit <= 0
        ? 0.0
        : (uploadsUsed / uploadsLimit).clamp(0.0, 1.0);
    final uploadsLabel = uploadsLimit == -1
        ? '$uploadsUsed used'
        : '$uploadsUsed / $uploadsLimit';

    final chatLimit = sub.limits.chatMessagesPerDay;
    final chatUsed = sub.usage.chatMessagesUsed;
    final chatProgress = chatLimit <= 0
        ? 0.0
        : (chatUsed / chatLimit).clamp(0.0, 1.0);
    final chatLabel = chatLimit == -1 ? '$chatUsed used' : '$chatUsed / $chatLimit';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('This month\'s usage', style: AppTextStyles.labelLarge),
          const SizedBox(height: 16),
          _UsageRow(
            icon: Icons.upload_file_rounded,
            label: 'Uploads',
            value: uploadsLabel,
            progress: uploadsProgress,
            isUnlimited: uploadsLimit == -1,
          ),
          const SizedBox(height: 14),
          _UsageRow(
            icon: Icons.chat_bubble_outline_rounded,
            label: 'AI chat today',
            value: chatLabel,
            progress: chatProgress,
            isUnlimited: chatLimit == -1,
          ),
        ],
      ),
    );
  }
}

class _UsageRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final double progress;
  final bool isUnlimited;

  const _UsageRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.progress,
    required this.isUnlimited,
  });

  Color get _barColor {
    if (isUnlimited) return AppColors.success;
    if (progress >= 0.9) return AppColors.error;
    if (progress >= 0.7) return AppColors.warning;
    return AppColors.primary;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: AppColors.textSecondary),
            const SizedBox(width: 8),
            Text(label,
                style: const TextStyle(
                    fontSize: 13, color: AppColors.textSecondary)),
            const Spacer(),
            Text(
              isUnlimited ? 'Unlimited' : value,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: isUnlimited ? 1.0 : progress,
            minHeight: 5,
            backgroundColor: AppColors.surfaceVariant,
            valueColor: AlwaysStoppedAnimation(_barColor),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Upgrade prompt — shown only for free users
// ─────────────────────────────────────────────────────────────────────────────

class _UpgradePrompt extends ConsumerWidget {
  final SubscriptionState sub;
  const _UpgradePrompt({required this.sub});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isStandard = sub.isStandard;
    final headline = isStandard ? 'Unlock Premium features' : 'Unlock more with Standard';
    final body = isStandard
        ? 'USMLE mode, 100 uploads, 100MB files, unlimited streak freezes & more.'
        : '20 uploads, custom difficulty, analytics & more.';
    final buttonLabel = isStandard ? 'Upgrade to Premium' : 'See plans';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Icon(
            isStandard ? Icons.workspace_premium : Icons.bolt_rounded,
            color: AppColors.primary,
            size: 28,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(headline,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary)),
                const SizedBox(height: 3),
                Text(body,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => DraggableScrollableSheet(
                initialChildSize: 0.92,
                maxChildSize: 0.97,
                minChildSize: 0.6,
                builder: (_, __) => const ClipRRect(
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(20)),
                  child: PaywallScreen(reason: UpgradeReason.generic),
                ),
              ),
            ),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                buttonLabel,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Limits card — shows all features for current plan
// ─────────────────────────────────────────────────────────────────────────────

class _LimitsCard extends StatelessWidget {
  final SubscriptionState sub;
  const _LimitsCard({required this.sub});

  @override
  Widget build(BuildContext context) {
    final l = sub.limits;

    String chatLabel() =>
        l.chatMessagesPerDay == -1 ? 'Unlimited' : '${l.chatMessagesPerDay}/day';

    String freezeLabel() => l.streakFreezesPerMonth == -1
        ? 'Unlimited'
        : l.streakFreezesPerMonth == 0
            ? 'Not available'
            : '${l.streakFreezesPerMonth}/month';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Your plan includes', style: AppTextStyles.labelLarge),
          const SizedBox(height: 16),
          _LimitRow(Icons.upload_file_rounded, 'Uploads / month',
              l.uploadsPerMonth == -1 ? 'Unlimited' : '${l.uploadsPerMonth}'),
          _LimitRow(Icons.folder_rounded, 'Max file size', '${l.maxFileSizeMb}MB'),
          _LimitRow(Icons.quiz_rounded, 'MCQs per document', '${l.mcqPerDoc}'),
          _LimitRow(Icons.style_rounded, 'Flashcards per document', '${l.flashcardPerDoc}'),
          _LimitRow(Icons.chat_bubble_outline_rounded, 'AI chat', chatLabel()),
          _LimitRow(Icons.tune_rounded, 'Custom difficulty',
              l.canSetDifficulty ? 'Yes' : 'No', l.canSetDifficulty),
          _LimitRow(Icons.medical_services_outlined, 'USMLE clinical mode',
              l.canUsmleMode ? 'Yes' : 'No', l.canUsmleMode),
          _LimitRow(Icons.download_rounded, 'Export PDF / CSV',
              l.canExport ? 'Yes' : 'No', l.canExport),
          _LimitRow(Icons.bar_chart_rounded, 'Performance analytics',
              l.hasAnalytics ? 'Yes' : 'No', l.hasAnalytics),
          _LimitRow(Icons.ac_unit_rounded, 'Streak freezes', freezeLabel(),
              l.streakFreezesPerMonth != 0),
        ],
      ),
    );
  }
}

class _LimitRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool? enabled; // null = neutral (numeric), true/false = yes/no coloring

  const _LimitRow(this.icon, this.label, this.value, [this.enabled]);

  @override
  Widget build(BuildContext context) {
    final Color valueColor;
    if (enabled == null) {
      valueColor = AppColors.textPrimary;
    } else if (enabled!) {
      valueColor = AppColors.success;
    } else {
      valueColor = AppColors.textMuted;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13, color: AppColors.textSecondary)),
          ),
          Text(value,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: valueColor)),
          if (enabled != null) ...[
            const SizedBox(width: 6),
            Icon(
              enabled! ? Icons.check_circle_rounded : Icons.cancel_rounded,
              size: 15,
              color: enabled! ? AppColors.success : AppColors.textMuted,
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Billing info card — shown for paid users
// ─────────────────────────────────────────────────────────────────────────────

class _BillingInfoCard extends StatelessWidget {
  final SubscriptionState sub;
  const _BillingInfoCard({required this.sub});

  static String formatDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Billing details', style: AppTextStyles.labelLarge),
          const SizedBox(height: 16),
          _InfoRow('Currency', sub.billingCurrency),
          _InfoRow('Country', sub.countryCode),
          if (sub.currentPeriodEnd != null)
            _InfoRow(
              sub.planStatus == PlanStatus.cancelled
                  ? 'Access until'
                  : 'Next renewal',
              _BillingInfoCard.formatDate(sub.currentPeriodEnd!),
            ),
          if (sub.trialEndsAt != null)
            _InfoRow('Trial ends', _BillingInfoCard.formatDate(sub.trialEndsAt!)),
          const _InfoRow(
            'Payment',
            'Card on file (Flutterwave)',
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 13, color: AppColors.textSecondary)),
          Text(value,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary)),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cancel card
// ─────────────────────────────────────────────────────────────────────────────

// ─────────────────────────────────────────────────────────────────────────────
// Restore purchases card (Android / Google Play only)
// ─────────────────────────────────────────────────────────────────────────────

class _RestoreCard extends StatelessWidget {
  final bool isLoading;
  final VoidCallback onRestore;

  const _RestoreCard({required this.isLoading, required this.onRestore});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isLoading ? null : onRestore,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            if (isLoading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColors.primary),
              )
            else
              const Icon(Icons.restore_rounded,
                  size: 18, color: AppColors.primary),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Restore purchases',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Already subscribed on this Google account?',
                    style:
                        TextStyle(fontSize: 11, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cancel card
// ─────────────────────────────────────────────────────────────────────────────

class _CancelCard extends StatelessWidget {
  final SubscriptionState sub;
  final bool isLoading;
  final VoidCallback onCancel;

  const _CancelCard({
    required this.sub,
    required this.isLoading,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    if (sub.planStatus == PlanStatus.cancelled) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(
          children: [
            Icon(Icons.info_outline_rounded,
                size: 18, color: AppColors.textMuted),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Your subscription is cancelled. Access continues until the end of your billing period.',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      onTap: isLoading ? null : onCancel,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.error.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.error.withValues(alpha: 0.2)),
        ),
        child: Row(
          children: [
            if (isLoading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColors.error),
              )
            else
              const Icon(Icons.cancel_outlined,
                  size: 18, color: AppColors.error),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Cancel subscription',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.error),
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 18, color: AppColors.error),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Change plan card — lets paid users switch between Standard and Premium
// ─────────────────────────────────────────────────────────────────────────────

class _ChangePlanCard extends StatelessWidget {
  const _ChangePlanCard();

  void _openPaywall(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        maxChildSize: 0.97,
        minChildSize: 0.6,
        builder: (_, __) => const ClipRRect(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          child: PaywallScreen(reason: UpgradeReason.generic),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _openPaywall(context),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: const Row(
          children: [
            Icon(Icons.swap_horiz_rounded, size: 18, color: AppColors.primary),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Change plan',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Upgrade or switch to a different plan',
                    style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 18, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}
