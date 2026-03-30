import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/notification_service.dart';

// ---------------------------------------------------------------------------
// Auth state
// ---------------------------------------------------------------------------
class AuthState {
  final User? user;
  final bool loading;
  const AuthState({this.user, this.loading = false});
  AuthState copyWith({User? user, bool? loading}) =>
      AuthState(user: user ?? this.user, loading: loading ?? this.loading);
}

// ---------------------------------------------------------------------------
// Notifier
// ---------------------------------------------------------------------------
class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier() : super(const AuthState()) {
    _init();
  }

  SupabaseClient? get _client {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  void _init() {
    try {
      final client = _client;
      if (client == null) return;
      final session = client.auth.currentSession;
      state = AuthState(user: session?.user);
      client.auth.onAuthStateChange.listen((data) {
        state = AuthState(user: data.session?.user);
      });
    } catch (e) {
      debugPrint('[AuthNotifier] init error: $e');
    }
  }

  Future<void> signUp({
    required String email,
    required String password,
    required String displayName,
    String? phone,
    String? username,
  }) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');
    state = state.copyWith(loading: true);
    try {
      final res = await client.auth.signUp(
        email: email,
        password: password,
        data: {'display_name': displayName},
      );
      if (res.user != null) {
        await client.from('profiles').upsert({
          'id': res.user!.id,
          'display_name': displayName,
          'email': email,
          if (phone != null && phone.isNotEmpty) 'phone': phone,
          if (username != null && username.isNotEmpty) 'username': username,
        });
        // If phone provided, trigger OTP via Supabase so user can verify
        if (phone != null && phone.isNotEmpty) {
          await client.auth.updateUser(UserAttributes(phone: phone));
        }
        await NotificationService.requestPermission();
        await NotificationService.registerToken();
      }
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  /// Verifies the OTP sent to [phone] after updateUser(phone:) was called.
  Future<void> verifyPhone({
    required String phone,
    required String token,
  }) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');
    await client.auth.verifyOTP(
      phone: phone,
      token: token,
      type: OtpType.phoneChange,
    );
  }

  /// Re-sends the phone OTP for the current user.
  Future<void> resendPhoneOtp(String phone) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');
    await client.auth.updateUser(UserAttributes(phone: phone));
  }

  Future<void> signIn({required String email, required String password}) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');
    state = state.copyWith(loading: true);
    try {
      await client.auth.signInWithPassword(email: email, password: password);
      await NotificationService.requestPermission();
      await NotificationService.registerToken();
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  Future<void> signOut() async {
    try {
      await NotificationService.removeToken();
      await _client?.auth.signOut();
    } catch (e) {
      debugPrint('[AuthNotifier] signOut error: $e');
    }
  }
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------
final authProvider = StateNotifierProvider<AuthNotifier, AuthState>(
  (_) => AuthNotifier(),
);

final currentUserProvider = Provider<User?>((ref) {
  return ref.watch(authProvider).user;
});
