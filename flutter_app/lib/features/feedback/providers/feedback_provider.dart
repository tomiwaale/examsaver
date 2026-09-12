import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/app_update_service.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/feedback_models.dart';

/// Which build and OS the feedback came from. Captured automatically so a bug
/// report is actionable without a follow-up question.
String _currentPlatform() {
  if (kIsWeb) return 'web';
  try {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isLinux) return 'linux';
  } catch (_) {
    // Platform is unavailable on some targets — the column is nullable.
  }
  return 'unknown';
}

class FeedbackRepository {
  SupabaseClient get _db => Supabase.instance.client;

  /// Inserts through the submit_feedback RPC, which owns validation, the
  /// rate limit and the identity snapshot. Returns the new row's id.
  Future<String> submit({
    required FeedbackCategory category,
    required String message,
    String? contactEmail,
    String? screen,
  }) async {
    final id = await _db.rpc('submit_feedback', params: {
      'p_category': category.id,
      'p_message': message.trim(),
      'p_contact_email': contactEmail?.trim(),
      'p_app_version': AppUpdateService.displayVersion,
      'p_platform': _currentPlatform(),
      'p_screen': screen,
      'p_metadata': <String, dynamic>{},
    });
    return id as String;
  }

  Future<List<FeedbackModel>> myFeedback(String userId) async {
    final rows = await _db
        .from('feedback')
        .select('id, category, message, status, admin_note, created_at')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(50);

    return (rows as List)
        .map((r) => FeedbackModel.fromJson(r as Map<String, dynamic>))
        .toList();
  }
}

final feedbackRepositoryProvider =
    Provider<FeedbackRepository>((ref) => FeedbackRepository());

/// The signed-in user's own submissions, newest first.
final myFeedbackProvider = FutureProvider<List<FeedbackModel>>((ref) async {
  final userId = ref.watch(currentUserProvider)?.id;
  if (userId == null) return const [];
  return ref.read(feedbackRepositoryProvider).myFeedback(userId);
});
