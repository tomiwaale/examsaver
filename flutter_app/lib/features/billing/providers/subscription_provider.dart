import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/subscription_model.dart';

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
    return SubscriptionState(isLoading: user != null);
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
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  /// Called after a successful payment verification.
  Future<void> refreshAfterPayment() => fetchStatus();

  SubscriptionState _parseStatus(Map<String, dynamic> data) {
    final planStr = data['plan'] as String? ?? 'free';
    final statusStr = data['plan_status'] as String? ?? 'active';

    return SubscriptionState(
      plan: _parsePlan(planStr),
      planStatus: _parsePlanStatus(statusStr),
      billingCurrency: data['billing_currency'] as String? ?? 'NGN',
      countryCode: data['country_code'] as String? ?? 'NG',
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
