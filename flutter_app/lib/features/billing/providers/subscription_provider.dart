import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../../core/offline/offline_access.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/subscription_model.dart';

// Nigeria pays in Naira; every other country pays in USD. Which one applies is
// decided server-side (by request IP) and returned by /billing/status — the web
// browser locale is unreliable, so we no longer guess the currency on-device.
const _kFallbackCurrency = 'NGN';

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
        // Signed out: stop caching and drop what was cached. The outbox is
        // cleared separately, by OfflineAccess.switchUser.
        OfflineAccess.update(false);
      }
    });
  }

  static SubscriptionState _buildInitialState(Ref ref) {
    final user = ref.read(currentUserProvider);
    // Placeholder until /billing/status returns the server-resolved currency.
    // Default to NGN (our primary market) so a Nigerian user never briefly sees
    // USD; the backend flips non-NG users to USD from their request IP.
    return SubscriptionState(
      isLoading: user != null,
      billingCurrency: _kFallbackCurrency,
    );
  }

  Future<void> fetchStatus() async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return;

    state = state.copyWith(isLoading: true, error: null);

    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) return;

      final res = await BackendAuth.send(
        (token) => http.get(
          Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/status'),
          headers: {
            'Authorization': 'Bearer $token',
          },
        ),
      );

      if (res.statusCode != 200) {
        state = state.copyWith(isLoading: false, error: 'Failed to load plan status.');
        return;
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      state = _parseStatus(data);
      // Offline study is a premium entitlement. Push it out only here, on a
      // confirmed 200 — the catch below leaves a free-looking state behind, and
      // treating that as an answer would wipe a premium user's offline library
      // every time this call failed.
      await OfflineAccess.update(state.limits.hasOfflineMode);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  /// Called after a successful payment verification.
  Future<void> refreshAfterPayment() => fetchStatus();

  SubscriptionState _parseStatus(Map<String, dynamic> data) {
    final planStr = data['plan'] as String? ?? 'free';
    final plan = _parsePlan(planStr);
    final statusStr = data['plan_status'] as String? ?? 'active';

    // The backend is authoritative for currency: it locks paid users to what
    // they were charged and geo-locates free users by request IP. Trust it and
    // only fall back to NGN (primary market) if the field is somehow absent.
    final backendCurrency = data['billing_currency'] as String?;
    final currency = backendCurrency ?? _kFallbackCurrency;

    return SubscriptionState(
      plan: plan,
      planStatus: _parsePlanStatus(statusStr),
      billingCurrency: currency,
      countryCode: data['country_code'] as String? ?? 'NG',
      billingProvider: data['billing_provider'] as String?,
      currentPeriodEnd: _parseDate(data['current_period_end']),
      trialEndsAt: _parseDate(data['trial_ends_at']),
      // Absent on a backend deployed before migration 091 — default to a plain
      // paid/free reading rather than claiming a bonus that isn't there.
      bonusProUntil: _parseDate(data['bonus_pro_until']),
      planSource: data['plan_source'] as String? ??
          (plan == PlanTier.free ? 'none' : 'paid'),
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

  final res = await BackendAuth.send(
    (token) => http.get(
      Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/plans'),
      headers: {'Authorization': 'Bearer $token'},
    ),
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
