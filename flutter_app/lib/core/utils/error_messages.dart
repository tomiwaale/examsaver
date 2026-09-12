import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Converts a raw exception into short, friendly copy that is safe to show a
/// user, while logging the real error for debugging.
///
/// The backend and Supabase return strings meant for developers
/// ("Database error saving new user", "duplicate key value violates unique
/// constraint …", a Postgres error code). We never surface those verbatim —
/// we log them and show something reassuring and actionable instead.
///
/// [context] is a short tag for the debug log (e.g. 'create-subject').
/// [action] is an optional verb phrase describing what the user was trying to
/// do; it shapes the fallback copy, e.g. action: 'save your changes' →
/// "We couldn't save your changes. Please try again."
String friendlyError(Object error, {String? context, String? action}) {
  // Always log the real thing so it's visible in the console / crash tooling.
  debugPrint('[error${context != null ? ' · $context' : ''}] $error');

  // ── Generation stalled (client-side ceiling) ────────────────────────────
  // Checked before the network branch: the connection is fine here, so the
  // "check your internet" copy would send the user chasing the wrong problem.
  if (_isGenerationTimeout(error)) {
    return 'That took longer than expected, so we stopped waiting. '
        'Your material is fine — please try again.';
  }

  // ── Network / connectivity ──────────────────────────────────────────────
  if (_isNetworkError(error)) {
    return "We couldn't reach the server. Check your internet connection and try again.";
  }

  // ── AI capacity (backend 503) ───────────────────────────────────────────
  if (_isAiBusyError(error)) {
    return 'Our question generator is busy right now. Please try again in a few seconds.';
  }

  // ── Supabase auth errors ────────────────────────────────────────────────
  if (error is AuthException) {
    final message = _authMessage(error);
    if (message != null) return message;
  }

  // ── Upstream is down (gateway / origin) ─────────────────────────────────
  // Checked before the Postgrest branch: these arrive AS PostgrestExceptions
  // carrying a Cloudflare status, so the branch below would otherwise bury a
  // platform outage under the generic "please try again" fallback.
  if (_isUpstreamOutage(error)) {
    return "Our server isn't responding right now. This is on our side, not "
        'yours — please try again in a few minutes.';
  }

  // ── Supabase Postgrest (database) errors ────────────────────────────────
  if (error is PostgrestException) {
    final msg = error.message.toLowerCase();
    // SQLSTATE X0001 is our own convention for a database function raising copy
    // that is written for the user — "This competition is full", "That invite
    // code is not valid". Those are safe, and useful, to show verbatim.
    if (error.code == 'X0001') return error.message;
    if (error.code == '23505' || msg.contains('duplicate')) {
      return 'That already exists — try a different one.';
    }
    if (msg.contains('row-level security') ||
        msg.contains('permission denied') ||
        error.code == '42501') {
      return "You don't have permission to do that.";
    }
    // Any other DB error: never leak the SQL detail.
    return _fallback(action);
  }

  // ── Fallback ────────────────────────────────────────────────────────────
  return _fallback(action);
}

/// Auth-flow convenience wrapper. Same behaviour as [friendlyError] but with a
/// sign-in–specific fallback, for the login / register / password-reset screens.
String friendlyAuthError(Object error, {String? context}) {
  if (_isNetworkError(error)) {
    return "We couldn't reach the server. Check your internet connection and try again.";
  }
  if (error is AuthException) {
    final message = _authMessage(error);
    if (message != null) return message;
    return 'Something went wrong while signing you in. Please try again.';
  }
  return friendlyError(error, context: context);
}

// ── Helpers ─────────────────────────────────────────────────────────────────

String _fallback(String? action) => action != null
    ? "We couldn't $action right now. Please try again."
    : 'Something went wrong. Please try again.';

/// Backend AI-capacity failures (HTTP 503 from a generate/room endpoint).
/// Matched by string so this file stays free of feature-layer imports.
bool _isAiBusyError(Object error) {
  final s = error.toString().toLowerCase();
  return s.contains('ai service is busy') ||
      s.contains('question generator is busy') ||
      s.contains('server error 503') ||
      s.contains('503: {"detail"');
}

/// A generation request that blew through the client-side ceiling. Matched by
/// the marker string GenerationTimeoutException prints, so this file stays
/// free of feature-layer imports (same approach as [_isAiBusyError]).
bool _isGenerationTimeout(Object error) =>
    error.toString().contains('generation-timed-out');

/// The request reached the edge but the origin behind it did not answer:
/// Cloudflare 52x (522 is the one Supabase surfaces when Postgres has run out
/// of connections) and the standard gateway 5xx.
///
/// Distinct from [_isNetworkError] on purpose. That copy tells the user to
/// check their connection, which is actively misleading when their connection
/// is fine and the database is the thing that is down.
bool _isUpstreamOutage(Object error) {
  const codes = {
    '502', '503', '504', // gateway
    '520', '521', '522', '523', '524', '525', '526', '527', // Cloudflare
  };
  if (error is PostgrestException && codes.contains(error.code)) return true;

  // Edge-function and raw-HTTP failures do not carry a typed code, so fall
  // back to the shape Supabase prints for them.
  final s = error.toString().toLowerCase();
  return codes.any((c) => s.contains('error code: $c')) ||
      s.contains('bad gateway') ||
      s.contains('gateway timeout') ||
      s.contains('service unavailable');
}

bool _isNetworkError(Object error) {
  if (error is AuthRetryableFetchException ||
      error is SocketException ||
      error is TimeoutException ||
      error is HttpException) {
    return true;
  }
  // http package's ClientException and similar transport failures — matched by
  // string so we don't need to import every networking package here.
  final s = error.toString().toLowerCase();
  return s.contains('clientexception') ||
      s.contains('socketexception') ||
      s.contains('failed host lookup') ||
      s.contains('connection closed') ||
      s.contains('connection refused') ||
      s.contains('connection reset') ||
      s.contains('network is unreachable') ||
      s.contains('operation timed out');
}

/// Maps known Supabase [AuthException] cases to friendly copy, or null if it's
/// an auth error we don't have specific copy for.
String? _authMessage(AuthException error) {
  final msg = error.message.toLowerCase();

  if (msg.contains('database error') ||
      msg.contains('unexpected_failure') ||
      error.statusCode == '500') {
    return "We couldn't complete that right now. Please try again in a moment.";
  }
  // Raised by AuthNotifier.signUp when the requested username is taken —
  // checked before the email cases so 'already taken' isn't mistaken for one.
  if (msg.contains('username') && msg.contains('taken')) {
    return 'That username is already taken. Please choose another.';
  }
  if (msg.contains('already registered') ||
      msg.contains('already been registered') ||
      msg.contains('user already exists') ||
      msg.contains('account with this email already exists')) {
    return 'An account with this email already exists. Try signing in instead.';
  }
  // Signup confirmation codes: wrong, expired, or already used.
  if (msg.contains('token has expired') || msg.contains('otp_expired')) {
    return 'That code has expired. Tap resend to get a new one.';
  }
  if (msg.contains('invalid token') ||
      msg.contains('token not found') ||
      msg.contains('invalid otp')) {
    return 'That code is incorrect. Please check and try again.';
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
  return null;
}

/// True when [error] means the request never reached the server, as opposed to
/// the server answering with a refusal.
///
/// The offline layer needs this distinction to decide whether a failed write
/// should be queued for replay or reported to the user: a lost connection is
/// worth retrying, a 402 or a deleted study set never is.
bool isNetworkError(Object error) => _isNetworkError(error);
