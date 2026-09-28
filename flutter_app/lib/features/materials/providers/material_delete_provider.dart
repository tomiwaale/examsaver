import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../analytics/providers/analytics_provider.dart';
import '../../profile/providers/profile_provider.dart';
import 'materials_provider.dart';

class MaterialDeleteNotifier extends StateNotifier<String?> {
  final Ref _ref;

  MaterialDeleteNotifier(this._ref) : super(null);

  Future<void> deleteMaterial(String materialId) async {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) {
      throw Exception('Session expired. Please log in again.');
    }

    state = materialId;
    try {
      final uri = Uri.parse(
        '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/documents/$materialId',
      );
      final response = await BackendAuth.send(
        (token) => http.delete(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
          },
        ),
      );

      if (response.statusCode != 200 && response.statusCode != 204) {
        throw Exception(_errorMessage(response));
      }

      _ref.invalidate(materialsProvider);
      _ref.invalidate(materialDetailProvider(materialId));
      _ref.invalidate(profileStatsProvider);
      _ref.invalidate(analyticsProvider);
    } finally {
      state = null;
    }
  }

  static String _errorMessage(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is String && detail.isNotEmpty) return detail;
      }
    } catch (_) {}

    return 'Delete failed (${response.statusCode}).';
  }
}

final materialDeleteProvider =
    StateNotifierProvider<MaterialDeleteNotifier, String?>(
  MaterialDeleteNotifier.new,
);
