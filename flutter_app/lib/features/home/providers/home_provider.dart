import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../auth/providers/auth_provider.dart';

class HomeStats {
  final int streak;
  const HomeStats({required this.streak});
}

/// Fetches profile-level stats (streak) for the current user.
final homeStatsProvider = FutureProvider<HomeStats>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return const HomeStats(streak: 0);

  final response = await Supabase.instance.client
      .from('profiles')
      .select('streak')
      .eq('id', user.id)
      .single();

  return HomeStats(
    streak: (response['streak'] as int?) ?? 0,
  );
});
