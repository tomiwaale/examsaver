/// Campaign status for the signed-in user.
///
/// Caching here is SharedPreferences, not `lib/core/offline/`. That layer is
/// gated to Premium — `OfflineAccess` turns writes into no-ops below it — and
/// the audience this tracker exists for is free users, who are exactly the
/// people it would silently fail to cache for.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/utils/local_date.dart';
import '../../auth/providers/auth_provider.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../home/providers/home_provider.dart';
import '../models/campaign_status.dart';

/// Versioned so a payload change can never be read back as the old shape.
const _cacheKey = 'campaign_status_v1';
const _cacheStaleAfter = Duration(hours: 6);

/// Last known status, so a cold start shows the card instead of a spinner.
/// The card is a conversion surface; a spinner converts nobody.
class CampaignCache {
  static Future<void> write(Map<String, dynamic> payload) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey,
        jsonEncode({
          'fetched_at': DateTime.now().toIso8601String(),
          'payload': payload,
        }),
      );
    } catch (_) {
      // A cache that cannot be written is not a reason to fail the read.
    }
  }

  static Future<CampaignStatus?> read({bool allowStale = true}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return null;

      final decoded = (jsonDecode(raw) as Map).cast<String, dynamic>();
      final fetchedAt = DateTime.tryParse(decoded['fetched_at'] as String? ?? '');
      if (!allowStale &&
          (fetchedAt == null ||
              DateTime.now().difference(fetchedAt) > _cacheStaleAfter)) {
        return null;
      }

      final payload = (decoded['payload'] as Map?)?.cast<String, dynamic>();
      if (payload == null) return null;
      return CampaignStatus.fromJson(payload);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey);
    } catch (_) {
      // Nothing to do; a stale cache is bounded by _cacheStaleAfter anyway.
    }
  }
}

/// One RPC round trip, and never an exception.
///
/// Every failure path — signed out, offline, or an app build talking to a
/// database that has not run migration 102 — resolves to the last known status
/// or to [CampaignStatus.empty]. The home screen renders this above the fold,
/// so a throw here is a crash on the app's front door.
final campaignStatusProvider = FutureProvider<CampaignStatus>((ref) async {
  final userId = ref.watch(currentUserProvider)?.id;
  if (userId == null) {
    await CampaignCache.clear();
    return CampaignStatus.empty;
  }

  // Re-read after an upgrade, so subscribing from the paywall does not leave
  // the card still saying "you need a plan".
  ref.watch(subscriptionProvider);

  // Sequenced behind the home stats for the same reason restoreStateProvider
  // is: check_streak_reset() runs in there, and reading the streak first would
  // race it — showing yesterday's day count on the one open where it changed.
  await ref.watch(homeStatsProvider.future);

  try {
    final raw = await Supabase.instance.client.rpc(
      'my_campaign_status',
      params: {'p_today': localDateString(DateTime.now())},
    );

    final payload = (raw as Map?)?.cast<String, dynamic>();
    if (payload == null) return CampaignStatus.empty;

    await CampaignCache.write(payload);
    return CampaignStatus.fromJson(payload);
  } catch (_) {
    return await CampaignCache.read() ?? CampaignStatus.empty;
  }
});
