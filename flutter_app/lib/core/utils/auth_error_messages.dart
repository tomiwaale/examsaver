import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Converts a raw auth/network exception into a short, friendly message safe to
/// show a user, while logging the real error for debugging.
///
/// The backend deliberately returns generic strings like
/// "Database error saving new user" (a 500 unexpected_failure) that mean nothing
/// to a student. We never surface those verbatim — we log them and show a
/// reassuring, actionable message instead.
String friendlyAuthError(Object error, {String? context}) {
  // Always log the real thing so it's visible in the console / crash tooling.
  debugPrint('[auth-error${context != null ? ' · $context' : ''}] $error');

  // ── Network / connectivity ──────────────────────────────────────────────
  if (error is AuthRetryableFetchException ||
      error is SocketException ||
      error is TimeoutException) {
    return "We couldn't reach the server. Check your internet connection and try again.";
  }

  // ── Supabase auth errors ────────────────────────────────────────────────
  if (error is AuthException) {
    final msg = error.message.toLowerCase();

    if (msg.contains('database error') ||
        msg.contains('unexpected_failure') ||
        error.statusCode == '500') {
      return "We couldn't create your account right now. Please try again in a moment.";
    }
    if (msg.contains('already registered') ||
        msg.contains('already been registered') ||
        msg.contains('user already exists')) {
      return 'An account with this email already exists. Try signing in instead.';
    }
    if (msg.contains('invalid login credentials') ||
        msg.contains('invalid credentials')) {
      return 'Incorrect email or password. Please try again.';
    }
    if (msg.contains('email not confirmed')) {
      return 'Please confirm your email address before signing in.';
    }
    if (msg.contains('password') && msg.contains('should be')) {
      return 'Please choose a stronger password (at least 8 characters).';
    }
    if (msg.contains('rate limit') || msg.contains('too many')) {
      return 'Too many attempts. Please wait a moment and try again.';
    }
    // Any other auth error: don't leak the raw string.
    return 'Something went wrong while signing you in. Please try again.';
  }

  // ── Fallback ────────────────────────────────────────────────────────────
  return 'Something went wrong. Please try again.';
}
