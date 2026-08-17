import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../providers/auth_provider.dart';

/// Hard wall between signing up and using the app: the account exists but has
/// no session until the emailed 6-digit code is entered here.
///
/// Unlike [PhoneVerificationScreen] there is no "continue for now" escape —
/// Supabase has withheld the session, so there is nothing to continue into.
class EmailVerificationScreen extends ConsumerStatefulWidget {
  final String email;

  /// Send a fresh code on arrival. False when coming from registration (signUp
  /// already triggered the first mail), true when coming from a login attempt
  /// that bounced on an unconfirmed address, where the original code is likely
  /// expired.
  final bool autoSend;

  const EmailVerificationScreen({
    super.key,
    required this.email,
    this.autoSend = false,
  });

  @override
  ConsumerState<EmailVerificationScreen> createState() =>
      _EmailVerificationScreenState();
}

/// Number of boxes shown, and the length at which the code auto-submits.
///
/// MUST match "Email OTP Length" in Supabase (Authentication → Sign In /
/// Providers → Email). A mismatch is silent and total: the user can never
/// enter enough digits to submit. Boxes are laid out with Expanded, so any
/// length in the 6–10 range Supabase allows fits without overflowing.
const int _codeLength = 6;

class _EmailVerificationScreenState
    extends ConsumerState<EmailVerificationScreen> {
  final List<TextEditingController> _controllers =
      List.generate(_codeLength, (_) => TextEditingController());
  final List<FocusNode> _focusNodes =
      List.generate(_codeLength, (_) => FocusNode());

  bool _loading = false;
  bool _resending = false;
  int _resendCountdown = 60;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.autoSend) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resend(silent: true));
    } else {
      // The signup call already sent one — just gate the resend button.
      _startCountdown();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  void _startCountdown() {
    _timer?.cancel();
    setState(() => _resendCountdown = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_resendCountdown <= 1) {
        t.cancel();
        if (mounted) setState(() => _resendCountdown = 0);
      } else {
        if (mounted) setState(() => _resendCountdown--);
      }
    });
  }

  String get _code => _controllers.map((c) => c.text).join();

  void _clearCode() {
    for (final c in _controllers) {
      c.clear();
    }
    _focusNodes.first.requestFocus();
  }

  /// Spreads a multi-character entry across the boxes from [startIndex].
  ///
  /// Codes arrive by email, so most users copy the whole string rather than
  /// retyping it. Without this a paste would drop everything but the first
  /// digit — the field looks like it accepted the code but silently holds one
  /// character.
  void _distribute(String value, int startIndex) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      _controllers[startIndex].clear();
      return;
    }

    for (var i = 0; i < _codeLength; i++) {
      final source = i - startIndex;
      if (source >= 0 && source < digits.length) {
        _controllers[i].text = digits[source];
      }
    }

    final lastFilled =
        (startIndex + digits.length - 1).clamp(0, _codeLength - 1);
    _focusNodes[lastFilled].requestFocus();
    _controllers[lastFilled].selection = TextSelection.collapsed(
      offset: _controllers[lastFilled].text.length,
    );

    if (_code.length == _codeLength) {
      FocusScope.of(context).unfocus();
      _verify();
    }
  }

  Future<void> _verify() async {
    if (_code.length < 6 || _loading) return;

    setState(() => _loading = true);
    try {
      await ref.read(authProvider.notifier).verifyEmailOtp(
            email: widget.email,
            token: _code,
          );
      await OnboardingService.markCompleted();
      if (mounted) context.go(AppRoutes.firstRun);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyAuthError(e, context: 'verify-email')),
            backgroundColor: AppColors.error,
          ),
        );
        _clearCode();
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// [silent] suppresses the success toast, for the automatic send on arrival.
  Future<void> _resend({bool silent = false}) async {
    if (_resending) return;
    setState(() => _resending = true);
    try {
      await ref.read(authProvider.notifier).resendEmailOtp(widget.email);
      _startCountdown();
      if (mounted && !silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('New code sent to ${widget.email}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyAuthError(e, context: 'resend-email-code')),
            backgroundColor: AppColors.error,
          ),
        );
        // Let them retry rather than stranding them behind a countdown.
        setState(() => _resendCountdown = 0);
      }
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: false),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.mark_email_unread_outlined,
                    color: AppColors.primary, size: 28),
              ),
              const SizedBox(height: 24),
              const Text('Verify your\nemail address',
                  style: AppTextStyles.displayMedium),
              const SizedBox(height: 10),
              Text(
                'We sent a 6-digit code to\n${widget.email}',
                style: AppTextStyles.bodyMedium
                    .copyWith(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 40),

              // Code boxes — Expanded rather than a fixed width so longer codes
              // stay on one line on narrow phones.
              SizedBox(
                height: 56,
                child: Row(
                  children: [
                    for (var i = 0; i < _codeLength; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _controllers[i],
                          focusNode: _focusNodes[i],
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          autofocus: i == 0,
                          // No maxLength: it would truncate a pasted code to
                          // one character before _distribute ever sees it.
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          style: AppTextStyles.headingSmall,
                          decoration: InputDecoration(
                            counterText: '',
                            contentPadding: EdgeInsets.zero,
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                  color: AppColors.border, width: 1.5),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                  color: AppColors.primary, width: 2),
                            ),
                          ),
                          onChanged: (val) {
                            // Paste, or an autofilled code from the keyboard bar.
                            if (val.length > 1) {
                              _distribute(val, i);
                              return;
                            }
                            if (val.isNotEmpty && i < _codeLength - 1) {
                              _focusNodes[i + 1].requestFocus();
                            } else if (val.isEmpty && i > 0) {
                              _focusNodes[i - 1].requestFocus();
                            }
                            if (_code.length == _codeLength) {
                              FocusScope.of(context).unfocus();
                              _verify();
                            }
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 32),
              ExamSaverButton(
                label: 'Verify email',
                loading: _loading,
                onTap: _verify,
              ),
              const SizedBox(height: 20),
              Text(
                "Can't find it? Check your spam or promotions folder — it can "
                'take a minute to arrive.',
                style:
                    AppTextStyles.bodySmall.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: 20),

              // Resend
              Center(
                child: _resendCountdown > 0
                    ? Text(
                        'Resend code in ${_resendCountdown}s',
                        style: AppTextStyles.bodySmall
                            .copyWith(color: AppColors.textMuted),
                      )
                    : _resending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : GestureDetector(
                            onTap: _resend,
                            child: Text(
                              'Resend code',
                              style: AppTextStyles.bodyMedium.copyWith(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
              ),
              const SizedBox(height: 16),

              // Escape hatch: wrong address typed at signup.
              Center(
                child: TextButton(
                  onPressed: () => context.go(AppRoutes.register),
                  child: Text(
                    'Use a different email',
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
