import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Access tokens for calls to our backend and edge functions.
///
/// Supabase refreshes the session on a timer, and that timer does not run while
/// the app is suspended or its browser tab is asleep. The first call after
/// coming back could carry a token that expired while the app was away, and the
/// backend turned it away with a 401 — "Invalid token" on an upload. Every call
/// asks here instead of reading `currentSession` directly.
class BackendAuth {
  BackendAuth._();

  /// A token that is good right now: refreshed first when it has expired or is
  /// within Supabase's 30 s margin of doing so. Null when nobody is signed in.
  static Future<String?> accessToken({bool forceRefresh = false}) async {
    final auth = Supabase.instance.client.auth;
    final session = auth.currentSession;
    if (session == null) return null;
    if (!forceRefresh && !session.isExpired) return session.accessToken;

    try {
      // Concurrent callers share one refresh — gotrue de-duplicates it.
      final refreshed = await auth.refreshSession();
      return refreshed.session?.accessToken ?? session.accessToken;
    } catch (_) {
      // Offline, or the refresh token itself was revoked. Send what we have and
      // let the backend's answer reach the caller the way it always did.
      return session.accessToken;
    }
  }

  /// Sends the request [build] makes for a token. If the answer is a 401, the
  /// session is refreshed once and a newly built request goes out — an http
  /// request can only be sent once. Any other answer is returned untouched.
  static Future<T> send<T extends http.BaseResponse>(
    Future<T> Function(String token) build,
  ) =>
      sendWith(build, tokens: accessToken);

  @visibleForTesting
  static Future<T> sendWith<T extends http.BaseResponse>(
    Future<T> Function(String token) build, {
    required Future<String?> Function({bool forceRefresh}) tokens,
  }) async {
    final token = await tokens() ?? '';
    final response = await build(token);
    if (response.statusCode != 401) return response;

    final fresh = await tokens(forceRefresh: true);
    // The refresh failed and handed back the same token: a second send would
    // only earn a second 401, so the caller gets the first one, body intact.
    if (fresh == null || fresh == token) return response;

    if (response is http.StreamedResponse) {
      await response.stream.drain<void>();
    }
    return build(fresh);
  }
}
