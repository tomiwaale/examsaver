import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/providers/auth_provider.dart';
import '../models/referral_models.dart';

class ReferralRepository {
  SupabaseClient get _db => Supabase.instance.client;

  /// Code + counts in one round trip. The RPC mints the user's code on first
  /// call, so this works even for an account created before migration 091.
  Future<ReferralSummary> summary() async {
    final rows = await _db.rpc('my_referral_summary');

    // RETURNS TABLE comes back as a list. It is empty only if the account row
    // could not be created at all — surface that as "no code yet" rather than
    // throwing, so the screen can offer a retry.
    final list = (rows as List?) ?? const [];
    if (list.isEmpty) {
      return const ReferralSummary(
        code: '',
        pendingCount: 0,
        qualifiedCount: 0,
        rewardedCount: 0,
        daysEarned: 0,
        monthlyRemaining: 0,
      );
    }
    return ReferralSummary.fromJson(list.first as Map<String, dynamic>);
  }

  /// The people this user invited. RLS scopes this to rows where the caller is
  /// the referrer, so no user-id filter is needed here.
  Future<List<ReferralModel>> myReferrals() async {
    final rows = await _db
        .from('referrals')
        .select('id, status, reward_days, created_at, rewarded_at')
        .order('created_at', ascending: false)
        .limit(100);

    return (rows as List)
        .map((r) => ReferralModel.fromJson(r as Map<String, dynamic>))
        .toList();
  }
}

final referralRepositoryProvider =
    Provider<ReferralRepository>((ref) => ReferralRepository());

final referralSummaryProvider = FutureProvider<ReferralSummary>((ref) async {
  if (ref.watch(currentUserProvider) == null) {
    throw StateError('Not signed in');
  }
  return ref.read(referralRepositoryProvider).summary();
});

final myReferralsProvider = FutureProvider<List<ReferralModel>>((ref) async {
  if (ref.watch(currentUserProvider) == null) return const [];
  return ref.read(referralRepositoryProvider).myReferrals();
});
