import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as fb;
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

  /// Non-null while the user has signed up but hasn't yet verified their phone.
  /// Used by the router to suppress the post-login redirect so the verification
  /// screen can be shown.
  final String? pendingPhone;

  const AuthState({this.user, this.loading = false, this.pendingPhone});

  AuthState copyWith({
    User? user,
    bool? loading,
    // Use a sentinel so callers can explicitly clear pendingPhone to null.
    Object? pendingPhone = _keep,
  }) =>
      AuthState(
        user: user ?? this.user,
        loading: loading ?? this.loading,
        pendingPhone:
            pendingPhone == _keep ? this.pendingPhone : pendingPhone as String?,
      );
}

const _keep = Object();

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

  /// Stores the Firebase verificationId between [sendPhoneOtp] and [verifyPhoneOtp].
  String? _verificationId;

  void _init() {
    try {
      final client = _client;
      if (client == null) return;
      final session = client.auth.currentSession;
      state = AuthState(user: session?.user);
      if (session?.user != null) {
        unawaited(NotificationService.syncTokenForCurrentUser());
      }
      client.auth.onAuthStateChange.listen((data) {
        // Preserve pendingPhone so a mid-signup auth event doesn't clear it
        // and trigger the router redirect before we reach the verify screen.
        state = state.copyWith(user: data.session?.user, loading: false);
        if (data.session?.user != null) {
          unawaited(NotificationService.syncTokenForCurrentUser());
        }
      });
    } catch (e) {
      debugPrint('[AuthNotifier] init error: $e');
    }
  }

  Future<void> signUp({
    required String email,
    required String password,
    required String displayName,
    required String phone,
    String? username,
  }) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');

    // Set pendingPhone BEFORE the Supabase call so that when onAuthStateChange
    // fires (making the user "logged in"), the router sees pendingPhone and
    // does NOT redirect away from the register/phone-verify screens.
    state = state.copyWith(loading: true, pendingPhone: phone);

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
        });
        if (username != null && username.isNotEmpty) {
          await client
              .from('profiles')
              .update({'username': username.trim()}).eq('id', res.user!.id);
        }
        await NotificationService.requestPermission();
        await NotificationService.registerToken();
      }
    } catch (e) {
      // On error, clear pendingPhone so the router works normally again.
      state = state.copyWith(loading: false, pendingPhone: null);
      rethrow;
    }

    state = state.copyWith(loading: false);
  }

  /// Clears the pending phone flag (called on skip or after successful verification).
  void clearPendingPhone() {
    state = state.copyWith(pendingPhone: null);
  }

  /// Sends a Firebase SMS verification code to [phone].
  Future<void> sendPhoneOtp(
    String phone, {
    VoidCallback? onAutoVerified,
  }) async {
    final completer = Completer<void>();

    await fb.FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: phone,
      timeout: const Duration(seconds: 60),
      verificationCompleted: (credential) async {
        // Android only: auto-retrieved or instant verification.
        try {
          await _applyPhoneCredential(phone, credential);
          clearPendingPhone();
          onAutoVerified?.call();
        } catch (e) {
          debugPrint('[AuthNotifier] auto-verify error: $e');
        }
      },
      verificationFailed: (e) {
        if (!completer.isCompleted) completer.completeError(e);
      },
      codeSent: (verificationId, _) {
        _verificationId = verificationId;
        if (!completer.isCompleted) completer.complete();
      },
      codeAutoRetrievalTimeout: (_) {},
    );

    return completer.future;
  }

  /// Verifies [smsCode] against the pending Firebase verification and stores
  /// the confirmed [phone] number in the Supabase profile.
  Future<void> verifyPhoneOtp(String phone, String smsCode) async {
    if (_verificationId == null) {
      throw Exception('No verification in progress — call sendPhoneOtp first');
    }
    final credential = fb.PhoneAuthProvider.credential(
      verificationId: _verificationId!,
      smsCode: smsCode,
    );
    await _applyPhoneCredential(phone, credential);
    _verificationId = null;
    clearPendingPhone();
  }

  /// Signs into Firebase with [credential] then persists the verified [phone]
  /// number in the Supabase profile.
  Future<void> _applyPhoneCredential(
    String phone,
    fb.PhoneAuthCredential credential,
  ) async {
    await fb.FirebaseAuth.instance.signInWithCredential(credential);
    final client = _client;
    if (client != null) {
      final userId = client.auth.currentUser?.id;
      if (userId != null) {
        await client.from('profiles').update({'phone': phone}).eq('id', userId);
      }
    }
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
