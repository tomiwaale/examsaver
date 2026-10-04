import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../../core/services/funnel.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../referrals/services/pending_referral.dart';

// ---------------------------------------------------------------------------
// Auth state
// ---------------------------------------------------------------------------
class AuthState {
  final User? user;
  final bool loading;

  const AuthState({this.user, this.loading = false});

  AuthState copyWith({
    User? user,
    bool? loading,
  }) =>
      AuthState(
        user: user ?? this.user,
        loading: loading ?? this.loading,
      );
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
        state = state.copyWith(user: data.session?.user, loading: false);
        if (data.session?.user != null) {
          unawaited(NotificationService.syncTokenForCurrentUser());
        }
      });
    } catch (e) {
      debugPrint('[AuthNotifier] init error: $e');
    }
  }

  /// Creates the account.
  ///
  /// Returns `true` when Supabase withheld the session because the address
  /// still needs confirming — the caller must route to the email-verification
  /// screen. Returns `false` when a session was issued immediately (the
  /// project has "Confirm email" turned off), meaning the user is already in.
  ///
  /// [displayName], [phone], [username] and [referralCode] are passed as signup
  /// metadata rather than written directly: with confirmation on there is no
  /// session yet, so an insert against `profiles` would be refused by RLS. The
  /// `handle_new_user` trigger (migrations 072, 091) copies them onto the
  /// profile and attributes the referral.
  Future<bool> signUp({
    required String email,
    required String password,
    required String displayName,
    required String phone,
    String? username,
    String? referralCode,
  }) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');

    state = state.copyWith(loading: true);

    try {
      // Check availability up front. The trigger silently skips a taken
      // username (it must never abort account creation), so without this the
      // user would land in the app with no username and no explanation.
      if (username != null && username.isNotEmpty) {
        final existing = await client
            .from('profiles')
            .select('id')
            .ilike('username', username)
            .limit(1)
            .maybeSingle();
        if (existing != null) {
          throw const AuthException('That username is already taken.');
        }
      }

      final code = referralCode?.trim().toUpperCase();

      final res = await client.auth.signUp(
        email: email,
        password: password,
        data: {
          'display_name': displayName,
          'phone': phone,
          if (username != null && username.isNotEmpty) 'username': username,
          if (code != null && code.isNotEmpty) 'referral_code': code,
        },
      );

      // The code has been handed over; drop it so it can never attach itself
      // to a different account later. attach_referral() ignores an unknown or
      // self-referring code, so there is nothing to retry if it didn't match.
      if (code != null && code.isNotEmpty) PendingReferral.clear();

      if (res.session == null) {
        // With confirmations on, Supabase does not reveal that an address is
        // already taken — it returns a decoy user with an empty identity list
        // and sends no mail. Without this the user would wait forever on the
        // verify screen for a code that was never sent.
        if (res.user?.identities?.isEmpty ?? false) {
          throw const AuthException(
            'An account with this email already exists. Try signing in instead.',
          );
        }
        // Otherwise the code really is in their inbox.
        return true;
      }

      await _completeProfileSetup(
        userId: res.user!.id,
        displayName: displayName,
        email: email,
        phone: phone,
        username: username,
      );
      return false;
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  /// Confirms a signup with the 6-digit code Supabase emailed to [email].
  ///
  /// On success a session exists, so this is also the first moment the profile
  /// can be written under the user's own credentials — we reconcile it from the
  /// signup metadata to repair anything the trigger had to skip.
  Future<void> verifyEmailOtp({
    required String email,
    required String token,
  }) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');

    state = state.copyWith(loading: true);
    try {
      final res = await client.auth.verifyOTP(
        type: OtpType.signup,
        email: email,
        token: token,
      );
      final user = res.user;
      if (res.session == null || user == null) {
        throw const AuthException('That code did not work. Please try again.');
      }

      final meta = user.userMetadata ?? const <String, dynamic>{};
      await _completeProfileSetup(
        userId: user.id,
        displayName: meta['display_name'] as String?,
        email: user.email ?? email,
        phone: meta['phone'] as String?,
        username: meta['username'] as String?,
      );
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  /// Re-sends the signup confirmation code to [email].
  Future<void> resendEmailOtp(String email) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');
    await client.auth.resend(type: OtpType.signup, email: email);
  }

  /// Writes the profile row and the onboarding answers. Requires a live
  /// session — call only once Supabase has issued one.
  ///
  /// Push permission is deliberately NOT requested here. A brand-new user has
  /// seen nothing worth being reminded about yet, and on the web a "Block" at
  /// this point is permanent. The quiz result screen asks instead, once they
  /// have finished something (see push_preprompt.dart).
  ///
  /// Every step is best-effort: the account already exists at this point, so a
  /// failure here must not read to the user as a failed signup.
  Future<void> _completeProfileSetup({
    required String userId,
    required String? displayName,
    required String email,
    required String? phone,
    String? username,
  }) async {
    final client = _client;
    if (client == null) return;

    try {
      await client.from('profiles').upsert({
        'id': userId,
        if (displayName != null && displayName.isNotEmpty)
          'display_name': displayName,
        'email': email,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
      });

      // Separate statement: a lost race on the unique index must not roll back
      // the profile itself. Only claim it if nobody has taken it meanwhile.
      if (username != null && username.isNotEmpty) {
        try {
          await client
              .from('profiles')
              .update({'username': username.trim().toLowerCase()})
              .eq('id', userId)
              .isFilter('username', null);
        } catch (e) {
          debugPrint('[AuthNotifier] username claim skipped: $e');
        }
      }
    } catch (e) {
      debugPrint('[AuthNotifier] profile setup error: $e');
    }

    // Separate statement again: these columns arrived in migration 113, and a
    // database without them must not cost the user their display name.
    try {
      final goal = await OnboardingService.goal();
      final subjects = await OnboardingService.subjects();
      if (goal != null || subjects.isNotEmpty) {
        await client.from('profiles').update({
          if (goal != null) 'study_goal': goal,
          if (subjects.isNotEmpty) 'study_subjects': subjects,
        }).eq('id', userId);
      }
    } catch (e) {
      debugPrint('[AuthNotifier] onboarding answers not saved: $e');
    }

    Funnel.track('account_ready');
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

  /// Sends the 6-digit recovery code to [email].
  ///
  /// No redirectTo: the reset is completed by typing the code into
  /// [ResetPasswordScreen], never by following a link. Link-based recovery
  /// would land on site_url and needs deep-link handling on native, which this
  /// app has none of — and the emailed link silently pointed at
  /// http://localhost:3000 until 2026-08-18, so nobody could ever finish a
  /// reset. The code path has no such failure mode.
  ///
  /// Supabase deliberately succeeds for addresses with no account (it refuses
  /// to leak who is registered), so a success here is NOT proof the email
  /// exists. Callers must phrase the confirmation accordingly.
  Future<void> sendPasswordReset(String email) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');
    await client.auth.resetPasswordForEmail(email);
  }

  /// Completes a reset: exchanges the emailed code for a session, then writes
  /// the new password.
  ///
  /// The two calls are inseparable — verifyOTP is what mints the session, and
  /// updateUser refuses to run without one. That ordering has a consequence
  /// worth knowing: if the code is accepted but the password write fails, the
  /// user is signed in with their OLD password still active. The screen keeps
  /// them on the form in that case rather than routing away, so a retry
  /// finishes the job.
  Future<void> resetPasswordWithOtp({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');

    state = state.copyWith(loading: true);
    try {
      final res = await client.auth.verifyOTP(
        type: OtpType.recovery,
        email: email,
        token: token,
      );
      if (res.session == null) {
        throw const AuthException('That code did not work. Please try again.');
      }
      await client.auth.updateUser(UserAttributes(password: newPassword));
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');
    state = state.copyWith(loading: true);
    try {
      // No permission prompt here either — see _completeProfileSetup. The
      // auth listener in _init re-registers the token if permission was
      // already granted on this device.
      await client.auth.signInWithPassword(email: email, password: password);
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  Future<void> deleteAccount() async {
    final client = _client;
    if (client == null) throw Exception('Supabase not configured');

    final session = client.auth.currentSession;
    if (session == null) throw Exception('Not authenticated');

    state = state.copyWith(loading: true);
    try {
      final response = await BackendAuth.send(
        (token) => http.delete(
          Uri.parse('${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/users/me'),
          headers: {'Authorization': 'Bearer $token'},
        ),
      );
      if (response.statusCode != 204) {
        throw Exception('Failed to delete account');
      }
      await signOut();
    } catch (e) {
      state = state.copyWith(loading: false);
      rethrow;
    }
  }

  Future<void> signOut() async {
    final client = _client;

    try {
      await NotificationService.removeToken();
    } catch (e) {
      debugPrint('[AuthNotifier] signOut cleanup error: $e');
    }

    if (!kIsWeb) {
      try {
        await fb.FirebaseAuth.instance.signOut();
      } catch (e) {
        debugPrint('[AuthNotifier] firebase signOut error: $e');
      }
    }

    await client?.auth.signOut();
    state = const AuthState();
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
