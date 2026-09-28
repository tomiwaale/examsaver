import 'dart:async';
import 'dart:convert';
import 'dart:io' if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../services/flutterwave_web_service_stub.dart'
    if (dart.library.html) '../services/flutterwave_web_service.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/subscription_model.dart';
import '../providers/iap_provider.dart';
import '../providers/subscription_provider.dart';
import '../services/iap_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Upgrade reason — tells the screen which copy to show above the plans
// ─────────────────────────────────────────────────────────────────────────────

enum UpgradeReason {
  fileTooLarge,
  uploadLimit,
  mcqLimit,
  flashcardLimit,
  fillBlankLimit,
  chatLimit,
  topicQuizLimit,
  difficultyLocked,
  usmleMode,
  youtubeLocked,
  exportLocked,
  shareLocked,
  analyticsLocked,
  streakFreezeLocked,
  streakRestoreLocked,
  noteMinutesLimit,
  clinicalCaseLimit,
  generic,
}

extension UpgradeReasonX on UpgradeReason {
  String get headline {
    switch (this) {
      case UpgradeReason.fileTooLarge:
        return 'File too large';
      case UpgradeReason.uploadLimit:
        return "You've used all your uploads";
      case UpgradeReason.mcqLimit:
        return 'Question limit reached';
      case UpgradeReason.flashcardLimit:
        return 'Flashcard limit reached';
      case UpgradeReason.fillBlankLimit:
        return 'Fill-in-blank limit reached';
      case UpgradeReason.chatLimit:
        return "Daily chat limit reached";
      case UpgradeReason.topicQuizLimit:
        return 'Topic quiz limit reached';
      case UpgradeReason.difficultyLocked:
        return 'Unlock difficulty control';
      case UpgradeReason.usmleMode:
        return 'USMLE Clinical Mode';
      case UpgradeReason.youtubeLocked:
        return 'Study from YouTube';
      case UpgradeReason.exportLocked:
        return 'Export your study sets';
      case UpgradeReason.shareLocked:
        return 'Share with friends';
      case UpgradeReason.analyticsLocked:
        return 'See your weak spots';
      case UpgradeReason.streakFreezeLocked:
        return "Protect your streak";
      case UpgradeReason.streakRestoreLocked:
        return 'Get your streak back';
      case UpgradeReason.noteMinutesLimit:
        return 'Out of recording minutes';
      case UpgradeReason.clinicalCaseLimit:
        return 'Out of clinical cases';
      case UpgradeReason.generic:
        return 'Upgrade your plan';
    }
  }

  String get subtext {
    switch (this) {
      case UpgradeReason.fileTooLarge:
        return 'Upgrade to upload larger documents — up to 100MB on Premium.';
      case UpgradeReason.uploadLimit:
        return 'Upgrade to keep learning this month with more uploads.';
      case UpgradeReason.mcqLimit:
        return 'Generate up to 200 MCQs per document with Premium.';
      case UpgradeReason.flashcardLimit:
        return 'Generate up to 150 flashcards per document with Premium.';
      case UpgradeReason.fillBlankLimit:
        return 'Generate more fill-in-blank exercises with Premium.';
      case UpgradeReason.chatLimit:
        return 'Upgrade to Standard for unlimited AI chat with your documents.';
      case UpgradeReason.topicQuizLimit:
        return 'Upgrade for more quizzes from a typed topic — or upload your '
            'notes to get questions straight from your own syllabus.';
      case UpgradeReason.difficultyLocked:
        return 'Choose Easy, Medium, or Hard questions — available on Standard and above.';
      case UpgradeReason.usmleMode:
        return 'Turn your lecture notes into board-style clinical case vignettes. Premium only.';
      case UpgradeReason.youtubeLocked:
        return 'Paste a YouTube link and get questions and a summary from the '
            'video — available on Standard and above.';
      case UpgradeReason.exportLocked:
        return 'Download your study sets as PDF or CSV — available on Standard and above.';
      case UpgradeReason.shareLocked:
        return 'Send study sets to mutual friends — available on Standard and above.';
      case UpgradeReason.analyticsLocked:
        return 'See exactly which topics you struggle with most.';
      case UpgradeReason.streakFreezeLocked:
        return "Don't lose your streak. Freeze it and come back tomorrow.";
      case UpgradeReason.streakRestoreLocked:
        return 'Broke a long streak? Paid plans can restore it within 48 '
            'hours and pick up where you left off.';
      case UpgradeReason.noteMinutesLimit:
        return 'Record whole lectures and ward rounds, and turn them into '
            'notes, questions and summaries — 10 hours a month on Standard.';
      case UpgradeReason.clinicalCaseLimit:
        return 'Clerk a virtual patient end to end, present to a consultant '
            'and get marked the way finals are marked — 12 cases a month on '
            'Premium.';
      case UpgradeReason.generic:
        return 'Get more out of ExamSaver with a paid plan.';
    }
  }

  // Which plan should be pre-selected when this reason triggers the paywall
  PlanTier get suggestedPlan {
    switch (this) {
      case UpgradeReason.usmleMode:
        return PlanTier.premium;
      default:
        return PlanTier.standard;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Paywall screen
// ─────────────────────────────────────────────────────────────────────────────

class PaywallScreen extends ConsumerStatefulWidget {
  final UpgradeReason reason;
  final String? customMessage; // optional override from server 402 detail

  const PaywallScreen({
    super.key,
    this.reason = UpgradeReason.generic,
    this.customMessage,
  });

  @override
  ConsumerState<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends ConsumerState<PaywallScreen> {
  late PlanTier _selectedPlan;
  String _billingCycle = 'monthly'; // 'weekly' | 'monthly' | 'yearly'

  /// How the footer describes the charge cadence.
  static String _billedAdverb(String cycle) {
    switch (cycle) {
      case 'weekly':
        return 'weekly';
      case 'yearly':
        return 'annually';
      default:
        return 'monthly';
    }
  }
  bool _isLoading = false;

  StreamSubscription<PurchaseResult>? _iapSub;

  /// Whether the weekly cycle can actually be bought on this platform.
  ///
  /// Checked against loaded products rather than against the platform: on
  /// Android the weekly base plans have to exist in Play Console before
  /// `subscribe()` can find a product, and until they do, showing the tab
  /// dead-ends the user on a developer-facing "not found in Play Store"
  /// string. Driving the tab off product availability means it appears by
  /// itself once the base plans go live — a store rollout and an app rollout
  /// are weeks apart, and this closes that gap.
  ///
  /// Web and iOS go through Flutterwave, where weekly is already live.
  bool get _weeklyAvailable {
    if (kIsWeb || !Platform.isAndroid) return true;
    final products = ref.read(iapServiceProvider).products;
    return kIapWeeklyProductIds.every(products.containsKey);
  }

  @override
  void initState() {
    super.initState();
    _selectedPlan = widget.reason.suggestedPlan;

    // Standard subscribers can only go up to Premium.
    if (ref.read(subscriptionProvider).isStandard) {
      _selectedPlan = PlanTier.premium;
    }
    // Premium subscribers default to their current plan; tapping Standard downgrades.
    if (ref.read(subscriptionProvider).isPremium) {
      _selectedPlan = PlanTier.premium;
    }

    if (!kIsWeb && Platform.isAndroid) {
      // Pre-load Play Store products so the purchase sheet opens immediately.
      // Products arrive after the first frame, so the weekly tab is hidden
      // until they do — and the cycle is re-checked once they land, in case
      // weekly was selected before we knew whether it could be bought.
      ref.read(iapInitProvider.future).whenComplete(() {
        if (!mounted) return;
        if (_billingCycle == 'weekly' && !_weeklyAvailable) {
          setState(() => _billingCycle = 'monthly');
        } else {
          setState(() {}); // Reveal the weekly tab if the products loaded.
        }
      });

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
        setState(() => _isLoading = true);

      case PurchaseResultStatus.success:
        setState(() => _isLoading = false);
        ref.read(subscriptionProvider.notifier).refreshAfterPayment();
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Subscription activated!'),
            backgroundColor: AppColors.success,
          ),
        );

      case PurchaseResultStatus.error:
        setState(() => _isLoading = false);
        _showError(result.error ?? 'Purchase failed');

      case PurchaseResultStatus.canceled:
        setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = ref.watch(subscriptionProvider);
    final pricing = ref.watch(planPricingProvider).valueOrNull;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header ──────────────────────────────────────────────────
              _Header(
                headline: widget.reason.headline,
                subtext: widget.customMessage ?? widget.reason.subtext,
              ),
              const SizedBox(height: 24),

              // Someone riding referral days already has premium and nothing to
              // buy today. Say what they have and when it runs out, instead of
              // pushing an upgrade they'd be paying for twice.
              if (sub.isOnReferralBonus && sub.bonusProUntil != null) ...[
                _ReferralBonusBanner(until: sub.bonusProUntil!),
                const SizedBox(height: 16),
              ],

              // ── Billing cycle toggle ────────────────────────────────────
              _BillingCycleToggle(
                selected: _billingCycle,
                showWeekly: _weeklyAvailable,
                onChanged: (v) => setState(() => _billingCycle = v),
              ),
              const SizedBox(height: 16),

              // ── Plan cards ──────────────────────────────────────────────
              _PlanCard(
                tier: PlanTier.standard,
                billingCycle: _billingCycle,
                currency: sub.billingCurrency,
                pricing: pricing?['standard'],
                isSelected: _selectedPlan == PlanTier.standard,
                isCurrentPlan: sub.isStandard,
                onTap: sub.isStandard
                    ? () {}
                    : () => setState(() => _selectedPlan = PlanTier.standard),
              ),
              const SizedBox(height: 12),
              _PlanCard(
                tier: PlanTier.premium,
                billingCycle: _billingCycle,
                currency: sub.billingCurrency,
                pricing: pricing?['premium'],
                isSelected: _selectedPlan == PlanTier.premium,
                isCurrentPlan: sub.isPremium,
                onTap: () => setState(() => _selectedPlan = PlanTier.premium),
                badge: sub.isStandard ? null : 'Most Popular',
              ),
              const SizedBox(height: 28),

              // ── CTA button ──────────────────────────────────────────────
              _CtaButton(
                plan: _selectedPlan,
                billingCycle: _billingCycle,
                isLoading: _isLoading,
                isCurrentPlan: (sub.isPremium && _selectedPlan == PlanTier.premium) ||
                    (sub.isStandard && _selectedPlan == PlanTier.standard),
                isDowngrade: sub.isPremium && _selectedPlan == PlanTier.standard,
                onTap: _handleUpgrade,
              ),
              const SizedBox(height: 12),

              // ── Fine print ──────────────────────────────────────────────
              Text(
                'Cancel anytime · Billed ${_billedAdverb(_billingCycle)} · '
                '${!kIsWeb && Platform.isAndroid ? 'Managed by Google Play' : 'Secured by Flutterwave'}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 24),

              // ── Feature comparison ───────────────────────────────────────
              const _FeatureComparison(),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleUpgrade() async {
    if (_isLoading) return;

    final sub = ref.read(subscriptionProvider);

    // Prevent double-subscribing across providers: a live subscription must be
    // managed on the channel that owns it, or the user gets charged twice.
    if (sub.isPaid) {
      if (kIsWeb && sub.isGooglePlayManaged) {
        _showError(
          'Your subscription is managed by Google Play. Open the ExamSaver app '
          'on Android to change or cancel it.',
        );
        return;
      }
      if (!kIsWeb && Platform.isAndroid && sub.isFlutterwaveManaged) {
        _showError(
          'Your subscription was purchased on the web. Manage or cancel it there '
          'before changing plans.',
        );
        return;
      }
    }

    final isDowngrade = sub.isPremium && _selectedPlan == PlanTier.standard;

    if (isDowngrade) {
      final confirmed = await _confirmDowngrade();
      if (!confirmed || !mounted) return;
    }

    if (kIsWeb) {
      await _handleFlutterwaveInline();
    } else if (Platform.isAndroid) {
      await _handlePlayBilling();
    } else {
      await _handleFlutterwaveCheckout();
    }
  }

  Future<bool> _confirmDowngrade() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Switch to Standard?'),
        content: const Text(
          "You'll lose Premium features — USMLE mode, 100 uploads/month, "
          "unlimited streak freezes, and offline access.\n\n"
          "The switch takes effect once your new Standard payment is processed. "
          "Your current Premium period will not be refunded.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Premium'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Switch to Standard'),
          ),
        ],
      ),
    );
    return result == true;
  }

  // ── Flutterwave Inline (Web) ───────────────────────────────────────────────
  Future<void> _handleFlutterwaveInline() async {
    final authUser = Supabase.instance.client.auth.currentUser;
    final session = Supabase.instance.client.auth.currentSession;
    if (authUser == null || session == null) return;

    setState(() => _isLoading = true);

    final planKey = _selectedPlan == PlanTier.premium ? 'premium' : 'standard';
    final sub = ref.read(subscriptionProvider);
    final currency = sub.billingCurrency;
    final userName =
        authUser.userMetadata?['display_name'] as String? ?? authUser.email ?? 'ExamSaver User';

    // Ask the backend to prepare the inline checkout. This gives us:
    //  • a fresh tx_ref (server-generated, consistent with verify endpoint)
    //  • the correct amount and currency
    //  • the Flutterwave payment_plan_id, which makes Flutterwave charge the
    //    card automatically every month/year and fire charge.completed webhooks.
    String txRef;
    double amount;
    int? paymentPlanId;
    String? publicKey;
    try {
      final prepareRes = await BackendAuth.send(
        (token) => http.post(
          Uri.parse(
              '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/prepare-inline'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'plan': planKey,
            'billing_cycle': _billingCycle,
            'currency': currency,
          }),
        ),
      );
      if (prepareRes.statusCode != 200) {
        _showError(_extractError(
            prepareRes.body, 'Could not prepare payment. Please try again.'));
        setState(() => _isLoading = false);
        return;
      }
      final prepareData = jsonDecode(prepareRes.body) as Map<String, dynamic>;
      txRef = prepareData['tx_ref'] as String;
      amount = (prepareData['amount'] as num).toDouble();
      paymentPlanId = prepareData['payment_plan_id'] as int?;
      publicKey = prepareData['public_key'] as String?;
    } catch (e) {
      _showError('Could not prepare payment: $e');
      setState(() => _isLoading = false);
      return;
    }

    try {
      final result = await openFlutterwaveInline(
        txRef: txRef,
        amount: amount,
        currency: currency,
        plan: planKey,
        billingCycle: _billingCycle,
        userId: authUser.id,
        userEmail: authUser.email ?? '',
        userName: userName,
        paymentPlanId: paymentPlanId,
        publicKey: publicKey,
      );

      if (!mounted) return;

      switch (result.status) {
        case FwResult.success:
          final ok =
              await verifyFlutterwavePayment(result.txRef!, result.transactionId!);
          if (ok) {
            await ref.read(subscriptionProvider.notifier).refreshAfterPayment();
            if (mounted) {
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Subscription activated!'),
                  backgroundColor: AppColors.success,
                ),
              );
            }
          } else {
            _showError(
                'Payment received but verification failed. Contact support if charged.');
          }
        case FwResult.canceled:
          break;
        case FwResult.error:
          _showError(result.error ?? 'Payment failed');
      }
    } catch (e) {
      _showError('Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ── Google Play Billing (Android) ──────────────────────────────────────────
  Future<void> _handlePlayBilling() async {
    setState(() => _isLoading = true);
    try {
      final iap = ref.read(iapServiceProvider);
      if (!iap.isAvailable) {
        _showError('Google Play Billing is not available on this device.');
        setState(() => _isLoading = false);
        return;
      }
      await iap.subscribe(
        plan: _selectedPlan == PlanTier.premium ? 'premium' : 'standard',
        cycle: _billingCycle,
      );
      // Result is delivered via _handleIapResult through the stream subscription.
    } catch (e) {
      _showError('Could not start purchase: $e');
      setState(() => _isLoading = false);
    }
  }

  // ── Flutterwave (non-web / non-Android redirect checkout) ─────────────────
  Future<void> _handleFlutterwaveCheckout() async {
    final user = ref.read(currentUserProvider);
    final session = Supabase.instance.client.auth.currentSession;
    if (user == null || session == null) return;

    setState(() => _isLoading = true);

    try {
      final sub = ref.read(subscriptionProvider);
      // Use /change-plan when the user already has an active paid subscription
      // so the backend can log the transition and the /verify endpoint knows
      // to treat this as a plan switch rather than a new subscription.
      final endpoint = sub.isPaid ? '/billing/change-plan' : '/billing/checkout';

      final res = await BackendAuth.send(
        (token) => http.post(
          Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}$endpoint'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'plan': _selectedPlan == PlanTier.premium ? 'premium' : 'standard',
            'billing_cycle': _billingCycle,
            'currency': sub.billingCurrency,
          }),
        ),
      );

      if (res.statusCode != 200) {
        _showError(_extractError(
            res.body, 'Could not create payment link. Please try again.'));
        return;
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final link = data['payment_link'] as String?;
      final txRef = data['tx_ref'] as String?;

      if (link == null || txRef == null) {
        _showError('Invalid response from payment server.');
        return;
      }

      final uri = Uri.parse(link);
      final opened = await launchUrl(uri, mode: LaunchMode.inAppBrowserView) ||
          await launchUrl(uri, mode: LaunchMode.externalApplication) ||
          await launchUrl(uri, mode: LaunchMode.platformDefault);

      if (!opened) {
        _showError(
            'Could not open payment page. Please check that a browser is available.');
        return;
      }

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => _PaymentPendingScreen(txRef: txRef),
          ),
        );
      }
    } catch (e) {
      _showError('Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: AppColors.error),
    );
  }

  /// Surfaces the backend's real error (FastAPI puts it in `detail`) instead of
  /// a generic message, so billing failures — e.g. a misconfigured Flutterwave
  /// key returning a 502 — are diagnosable from the app rather than opaque.
  String _extractError(String body, String fallback) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] is String) {
        final detail = (decoded['detail'] as String).trim();
        if (detail.isNotEmpty) return detail;
      }
    } catch (_) {}
    return fallback;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

/// Shown when the user's premium access came from referral days rather than a
/// payment (migration 091).
class _ReferralBonusBanner extends StatelessWidget {
  const _ReferralBonusBanner({required this.until});

  final DateTime until;

  @override
  Widget build(BuildContext context) {
    final days = until.difference(DateTime.now()).inDays;
    final remaining = days <= 0
        ? 'Your free Premium ends today.'
        : days == 1
            ? 'You have 1 day of free Premium left.'
            : 'You have $days days of free Premium left.';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.success.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.card_giftcard_rounded,
              color: AppColors.success, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '$remaining Invite more friends to keep it going, or subscribe '
              'below for good.',
              style: const TextStyle(
                fontSize: 13,
                height: 1.35,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String headline;
  final String subtext;

  const _Header({required this.headline, required this.subtext});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            gradient: AppColors.primaryGradient,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(Icons.workspace_premium,
              color: Colors.white, size: 32),
        ),
        const SizedBox(height: 16),
        Text(
          headline,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtext,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

class _BillingCycleToggle extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onChanged;

  /// Whether to offer the weekly tab at all. Hidden rather than disabled: a
  /// greyed-out tab invites a tap and then explains nothing.
  final bool showWeekly;

  const _BillingCycleToggle({
    required this.selected,
    required this.onChanged,
    this.showWeekly = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          // Weekly sits first because it is the smallest ask, not the best
          // value — it exists to get a first charge from someone who won't
          // commit to a month. The savings badge stays on yearly so the
          // cheapest-per-day option is still the one being recommended.
          if (showWeekly)
            _Tab(
              label: 'Weekly',
              value: 'weekly',
              selected: selected,
              onTap: onChanged,
            ),
          _Tab(
              label: 'Monthly',
              value: 'monthly',
              selected: selected,
              onTap: onChanged),
          _Tab(
            label: 'Yearly  −33%',
            value: 'yearly',
            selected: selected,
            onTap: onChanged,
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  final String label;
  final String value;
  final String selected;
  final ValueChanged<String> onTap;

  const _Tab({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isSelected = selected == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => onTap(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 4)
                  ]
                : [],
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
              color: isSelected ? AppColors.primary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final PlanTier tier;
  final String billingCycle;
  final String currency;
  final bool isSelected;
  final bool isCurrentPlan;
  final VoidCallback onTap;
  final String? badge;
  // Admin-editable prices from the backend; null → fall back to _prices below.
  final PlanPricing? pricing;

  const _PlanCard({
    required this.tier,
    required this.billingCycle,
    required this.currency,
    required this.isSelected,
    required this.onTap,
    this.isCurrentPlan = false,
    this.badge,
    this.pricing,
  });

  // Group thousands: 3500 -> "3,500".
  static String _grouped(int n) {
    final s = n.abs().toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  /// Per-month price string (e.g. "₦3,500", "$14.99", "₦2,333/mo").
  /// Uses live DB pricing when available, else the built-in fallback.
  String get _priceLabel {
    final isNgn = currency == 'NGN';
    if (pricing != null) {
      final full = pricing!.forCycle(billingCycle, isNgn: isNgn);
      if (full > 0) {
        // Yearly is shown per month so it can be compared with the monthly
        // price. Weekly is shown as-is: dividing it into a monthly figure
        // would advertise it as the cheaper option, which it isn't.
        final shown = billingCycle == 'yearly' ? full / 12 : full;
        final suffix = billingCycle == 'yearly' ? '/mo' : '';
        return isNgn
            ? '₦${_grouped(shown.round())}$suffix'
            : '\$${shown.toStringAsFixed(2)}$suffix';
      }
    }
    final planKey = tier == PlanTier.premium ? 'premium' : 'standard';
    final currKey = isNgn ? 'NGN' : 'USD';
    return _prices[planKey]![billingCycle]![currKey]!;
  }

  static const _prices = {
    'standard': {
      'weekly':  {'NGN': '₦1,200', 'USD': r'$2.49'},
      'monthly': {'NGN': '₦3,500', 'USD': r'$6.99'},
      'yearly':  {'NGN': '₦2,333/mo', 'USD': r'$4.67/mo'},
    },
    'premium': {
      'weekly':  {'NGN': '₦2,200', 'USD': r'$4.99'},
      'monthly': {'NGN': '₦6,500', 'USD': r'$14.99'},
      'yearly':  {'NGN': '₦4,333/mo', 'USD': r'$10.00/mo'},
    },
  };

  static const _features = {
    PlanTier.standard: [
      '20 uploads/month',
      'Up to 25MB per file',
      '50 MCQs per document',
      'Easy / Medium / Hard difficulty',
      'Unlimited AI chat',
      'PDF & CSV export',
      '2 streak freezes/month',
      'Performance analytics',
    ],
    PlanTier.premium: [
      '100 uploads/month',
      'Up to 100MB per file',
      '200 MCQs per document',
      'USMLE clinical case questions',
      'Exam simulation mode',
      'Unlimited streak freezes',
      'Offline access',
      'Weekly progress report',
    ],
  };

  @override
  Widget build(BuildContext context) {
    final price = _priceLabel;
    final features = _features[tier]!;

    return GestureDetector(
      onTap: isCurrentPlan ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: isCurrentPlan
              ? AppColors.surfaceVariant
              : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isCurrentPlan
                ? AppColors.border
                : isSelected
                    ? AppColors.primary
                    : AppColors.border,
            width: isSelected && !isCurrentPlan ? 2 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected && !isCurrentPlan
                  ? AppColors.primary.withValues(alpha: 0.12)
                  : Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        padding: const EdgeInsets.all(16),
        child: Opacity(
          opacity: isCurrentPlan ? 0.6 : 1.0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Title row
              Row(
                children: [
                  Text(
                    tier == PlanTier.premium ? 'Premium' : 'Standard',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (isCurrentPlan) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.success.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'Current plan',
                        style: TextStyle(
                          fontSize: 10,
                          color: AppColors.success,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ] else if (badge != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        badge!,
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  // Radio indicator
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isCurrentPlan
                            ? AppColors.success
                            : isSelected
                                ? AppColors.primary
                                : AppColors.border,
                        width: 2,
                      ),
                      color: isCurrentPlan
                          ? AppColors.success
                          : isSelected
                              ? AppColors.primary
                              : Colors.transparent,
                    ),
                  child: isSelected
                      ? const Icon(Icons.check, size: 14, color: Colors.white)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 4),
            // Price
            Text(
              '$price / ${billingCycle == 'weekly' ? 'week' : 'month'}',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: isSelected ? AppColors.primary : AppColors.textPrimary,
              ),
            ),
            if (billingCycle == 'yearly')
              const Text(
                'Billed annually',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            if (billingCycle == 'weekly')
              const Text(
                'Renews every week',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            const SizedBox(height: 12),
            // Feature bullets
            ...features.map(
              (f) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded,
                        size: 16,
                        color:
                            isSelected ? AppColors.primary : AppColors.success),
                    const SizedBox(width: 8),
                    Text(f,
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

class _CtaButton extends StatelessWidget {
  final PlanTier plan;
  final String billingCycle;
  final bool isLoading;
  final bool isCurrentPlan;
  final bool isDowngrade;
  final VoidCallback onTap;

  const _CtaButton({
    required this.plan,
    required this.billingCycle,
    required this.isLoading,
    required this.isCurrentPlan,
    required this.isDowngrade,
    required this.onTap,
  });

  String get _label {
    if (isCurrentPlan) return 'Current plan';
    if (isDowngrade) return 'Switch to Standard';
    return plan == PlanTier.premium ? 'Start 7-day free trial' : 'Upgrade to Standard';
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;

    final disabled = isLoading || isCurrentPlan;
    return GestureDetector(
      onTap: disabled ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 52,
        decoration: BoxDecoration(
          gradient: isCurrentPlan ? null : AppColors.primaryGradient,
          color: isCurrentPlan ? AppColors.surfaceVariant : null,
          borderRadius: BorderRadius.circular(14),
          boxShadow: isCurrentPlan
              ? []
              : [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        alignment: Alignment.center,
        child: isLoading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    color: Colors.white, strokeWidth: 2),
              )
            : Text(
                label,
                style: TextStyle(
                  color: isCurrentPlan ? AppColors.textMuted : Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
    );
  }
}

class _FeatureComparison extends StatelessWidget {
  const _FeatureComparison();

  @override
  Widget build(BuildContext context) {
    const rows = [
      ['Uploads/month', '3', '20', '100'],
      ['Max file size', '5MB', '25MB', '100MB'],
      ['MCQs per doc', '15', '50', '200'],
      ['AI chat', '10/day', 'Unlimited', 'Unlimited'],
      ['Difficulty control', '✗', '✓', '✓'],
      ['USMLE mode', '✗', '✗', '✓'],
      ['Export PDF/CSV', '✗', '✓', '✓'],
      ['Analytics', '✗', '✓', '✓'],
      ['Streak freezes', '0', '2/month', 'Unlimited'],
      ['Offline access', '✗', '✗', '✓'],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Compare plans',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              // Header
              const _ComparisonRow(
                cells: ['', 'Free', 'Standard', 'Premium'],
                isHeader: true,
              ),
              const Divider(height: 1, color: AppColors.border),
              ...rows.asMap().entries.map(
                    (e) => Column(
                      children: [
                        _ComparisonRow(cells: e.value),
                        if (e.key < rows.length - 1)
                          const Divider(height: 1, color: AppColors.divider),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ComparisonRow extends StatelessWidget {
  final List<String> cells;
  final bool isHeader;

  const _ComparisonRow({required this.cells, this.isHeader = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: cells.asMap().entries.map((e) {
          final isLabel = e.key == 0;
          return Expanded(
            flex: isLabel ? 2 : 1,
            child: Text(
              e.value,
              textAlign: isLabel ? TextAlign.left : TextAlign.center,
              style: TextStyle(
                fontSize: isHeader ? 12 : 12,
                fontWeight:
                    isHeader || isLabel ? FontWeight.w600 : FontWeight.w400,
                color: isHeader
                    ? AppColors.primary
                    : isLabel
                        ? AppColors.textPrimary
                        : e.value == '✗'
                            ? AppColors.textMuted
                            : AppColors.textSecondary,
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Payment pending screen (shown after opening Flutterwave)
// ─────────────────────────────────────────────────────────────────────────────

class _PaymentPendingScreen extends ConsumerStatefulWidget {
  final String txRef;

  const _PaymentPendingScreen({required this.txRef});

  @override
  ConsumerState<_PaymentPendingScreen> createState() =>
      _PaymentPendingScreenState();
}

class _PaymentPendingScreenState extends ConsumerState<_PaymentPendingScreen> {
  bool _verifying = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.payment_rounded,
                  size: 72, color: AppColors.primary),
              const SizedBox(height: 24),
              const Text(
                'Complete your payment',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              const Text(
                'Finish the payment in your browser, then tap the button below to activate your plan.',
                style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: _verifying ? null : _checkPayment,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: _verifying
                      ? const CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2)
                      : const Text("I've paid — activate my plan",
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () =>
                    Navigator.of(context).popUntil((r) => r.isFirst),
                child: const Text('Cancel',
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _checkPayment() async {
    // At this point, Flutterwave has already redirected back.
    // The tx_ref is all we stored — in a full deep-link flow the tx_id would
    // come from the redirect URL. For simplicity we poll /billing/status to
    // see if the plan changed, which happens via the webhook.
    setState(() => _verifying = true);
    try {
      await ref.read(subscriptionProvider.notifier).refreshAfterPayment();
      final sub = ref.read(subscriptionProvider);
      if (!mounted) return;
      if (sub.isPaid) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Plan activated! Welcome to the upgrade.'),
            backgroundColor: AppColors.success,
          ),
        );
        Navigator.of(context).popUntil((r) => r.isFirst);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Payment not confirmed yet. Please wait a moment and try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }
}
