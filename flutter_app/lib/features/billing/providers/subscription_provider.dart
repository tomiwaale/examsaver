import 'dart:convert';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/subscription_model.dart';

// Nigeria pays in Naira; every other country pays in USD.
const _kNigeriaCode = 'NG';

// ─────────────────────────────────────────────────────────────────────────────
// Notifier
// ─────────────────────────────────────────────────────────────────────────────

class SubscriptionNotifier extends StateNotifier<SubscriptionState> {
  final Ref _ref;

  SubscriptionNotifier(this._ref) : super(_buildInitialState(_ref)) {
    // Fetch immediately if a session already exists (app cold-start while logged in).
    final user = _ref.read(currentUserProvider);
    if (user != null) fetchStatus();

    // React to auth changes: login → fetch, logout → reset.
    _ref.listen<User?>(currentUserProvider, (previous, next) {
      if (next != null && previous?.id != next.id) {
        fetchStatus();
      } else if (next == null) {
        state = const SubscriptionState();
      }
    });
  }

  static SubscriptionState _buildInitialState(Ref ref) {
    final user = ref.read(currentUserProvider);
    // Pre-set currency from device locale so the paywall shows local prices
    // immediately — before the backend fetch completes.
    return SubscriptionState(
      isLoading: user != null,
      billingCurrency: _localCurrency(),
    );
  }

  /// Synchronously derives a billing currency from the device locale.
  /// Nigeria → NGN, everywhere else → USD.
  static String _localCurrency() {
    try {
      final cc = PlatformDispatcher.instance.locale.countryCode?.toUpperCase() ?? '';
      return cc == _kNigeriaCode ? 'NGN' : 'USD';
    } catch (_) {
      return 'USD';
    }
  }

  Future<void> fetchStatus() async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return;

    state = state.copyWith(isLoading: true, error: null);

    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) return;

      final res = await http.get(
        Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/status'),
        headers: {
          'Authorization': 'Bearer ${session.accessToken}',
        },
      );

      if (res.statusCode != 200) {
        state = state.copyWith(isLoading: false, error: 'Failed to load plan status.');
        return;
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      state = _parseStatus(data);

      // For free users whose backend still has the default NGN, silently push
      // the locally-detected currency so future fetches return the right value.
      if (state.plan == PlanTier.free && state.billingCurrency == _localCurrency()) {
        _pushCurrencyToBackend(session.accessToken);
      }
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void _pushCurrencyToBackend(String accessToken) {
    final detected = _localCurrency();
    http.patch(
      Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/currency'),
      headers: {
        'Authorization': 'Bearer $accessToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'currency': detected}),
    ).ignore(); // fire-and-forget; never block the user on this
  }

  /// Called after a successful payment verification.
  Future<void> refreshAfterPayment() => fetchStatus();

  SubscriptionState _parseStatus(Map<String, dynamic> data) {
    final planStr = data['plan'] as String? ?? 'free';
    final plan = _parsePlan(planStr);
    final statusStr = data['plan_status'] as String? ?? 'active';

    // For paid users the backend currency is authoritative (locked to what was
    // charged). For free users use the locally-detected currency so the correct
    // prices appear immediately without waiting for a backend round-trip.
    final backendCurrency = data['billing_currency'] as String?;
    final currency = (plan == PlanTier.free)
        ? _localCurrency()
        : (backendCurrency ?? _localCurrency());

    return SubscriptionState(
      plan: plan,
      planStatus: _parsePlanStatus(statusStr),
      billingCurrency: currency,
      countryCode: data['country_code'] as String? ?? 'NG',
      billingProvider: data['billing_provider'] as String?,
      currentPeriodEnd: _parseDate(data['current_period_end']),
      trialEndsAt: _parseDate(data['trial_ends_at']),
      limits: PlanLimits.fromJson(data['limits'] as Map<String, dynamic>),
      usage: UsageStats.fromJson(data['usage'] as Map<String, dynamic>),
      isLoading: false,
    );
  }

  static PlanTier _parsePlan(String s) => switch (s) {
        'standard' => PlanTier.standard,
        'premium' => PlanTier.premium,
        _ => PlanTier.free,
      };

  static PlanStatus _parsePlanStatus(String s) => switch (s) {
        'trialing' => PlanStatus.trialing,
        'past_due' => PlanStatus.pastDue,
        'cancelled' => PlanStatus.cancelled,
        'expired' => PlanStatus.expired,
        _ => PlanStatus.active,
      };

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v as String);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Providers
// ─────────────────────────────────────────────────────────────────────────────

final subscriptionProvider =
    StateNotifierProvider<SubscriptionNotifier, SubscriptionState>(
  (ref) => SubscriptionNotifier(ref),
);

/// Plan prices from the backend (subscription_plans table, admin-editable),
/// keyed by plan id ('standard' | 'premium'). Empty map on error/no session —
/// the paywall falls back to its built-in defaults so it never shows blank.
final planPricingProvider = FutureProvider<Map<String, PlanPricing>>((ref) async {
  final session = Supabase.instance.client.auth.currentSession;
  if (session == null) return {};

  final res = await http.get(
    Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/plans'),
    headers: {'Authorization': 'Bearer ${session.accessToken}'},
  );
  if (res.statusCode != 200) return {};

  final data = jsonDecode(res.body) as Map<String, dynamic>;
  final plans = (data['plans'] as List?) ?? const [];
  final map = <String, PlanPricing>{};
  for (final p in plans) {
    final m = p as Map<String, dynamic>;
    final id = m['id'] as String?;
    if (id != null) map[id] = PlanPricing.fromJson(m);
  }
  return map;
});

/// Convenience — read plan tier anywhere
final planTierProvider = Provider<PlanTier>((ref) {
  return ref.watch(subscriptionProvider).plan;
});

/// Convenience — read limits anywhere
final planLimitsProvider = Provider<PlanLimits>((ref) {
  return ref.watch(subscriptionProvider).limits;
});

/// Convenience — read usage anywhere
final usageProvider = Provider<UsageStats>((ref) {
  return ref.watch(subscriptionProvider).usage;
});
