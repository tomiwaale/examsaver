import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../providers/auth_provider.dart';

/// Second half of "Forgot password?": the code from the recovery email plus the
/// new password, submitted together.
///
/// Deliberately code-based rather than link-based. A recovery link lands on
/// site_url with the token in the URL, which needs deep-link handling the
/// native app doesn't have — and mirrors [EmailVerificationScreen], so anyone
/// who has signed up already knows this screen.
///
/// Both fields are on one screen on purpose: verifying the code signs the user
/// in, so splitting them across two screens would leave anyone who dropped out
/// midway logged in without ever having changed their password.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  final String email;

  const ResetPasswordScreen({super.key, required this.email});

  @override
  ConsumerState<ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

/// Must match "Email OTP Length" in Supabase — see the note in
/// email_verification_screen.dart, which shares this constraint.
const int _codeLength = 6;

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final List<TextEditingController> _controllers =
      List.generate(_codeLength, (_) => TextEditingController());
  final List<FocusNode> _focusNodes =
      List.generate(_codeLength, (_) => FocusNode());
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _passwordFocus = FocusNode();

  bool _obscure = true;
  bool _loading = false;
  bool _resending = false;
  int _resendCountdown = 60;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // The sheet on the login screen already sent the first code.
    _startCountdown();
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
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    _passwordFocus.dispose();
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

  /// Spreads a pasted code across the boxes. Same reasoning as the signup
  /// verification screen: people copy the whole string out of the email, and
  /// without this only the first digit would survive.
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
    if (_code.length == _codeLength) {
      // Unlike signup there is nothing to auto-submit — the password is still
      // empty — so hand them straight to the field they have to fill next.
      _passwordFocus.requestFocus();
    } else {
      _focusNodes[lastFilled].requestFocus();
      _controllers[lastFilled].selection = TextSelection.collapsed(
        offset: _controllers[lastFilled].text.length,
      );
    }
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!_formKey.currentState!.validate()) return;
    if (_code.length < _codeLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the 6-digit code from your email')),
      );
      return;
    }

    setState(() => _loading = true);
    try {
      await ref.read(authProvider.notifier).resetPasswordWithOtp(
            email: widget.email,
            token: _code,
            newPassword: _passwordCtrl.text,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password updated — you\'re signed in.')),
        );
        // verifyOTP already issued a session, so there is nothing left to log
        // into. Home, not login.
        context.go(AppRoutes.home);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyAuthError(e, context: 'reset-password')),
            backgroundColor: AppColors.error,
          ),
        );
        // Only the code is worth clearing: a rejected code is the common
        // failure, and wiping a password they just typed twice is punishing.
        _clearCode();
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resend() async {
    if (_resending) return;
    setState(() => _resending = true);
    try {
      await ref.read(authProvider.notifier).sendPasswordReset(widget.email);
      _startCountdown();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('New code sent to ${widget.email}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyAuthError(e, context: 'resend-reset-code')),
            backgroundColor: AppColors.error,
          ),
        );
        setState(() => _resendCountdown = 0);
      }
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(AppRoutes.login),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.lock_reset_rounded,
                      color: AppColors.primary, size: 28),
                ),
                const SizedBox(height: 24),
                const Text('Choose a new\npassword',
                    style: AppTextStyles.displayMedium),
                const SizedBox(height: 10),
                Text(
                  'We sent a 6-digit code to\n${widget.email}',
                  style: AppTextStyles.bodyMedium
                      .copyWith(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 32),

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
                            // No maxLength — it would truncate a pasted code
                            // before _distribute could spread it.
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
                              if (val.length > 1) {
                                _distribute(val, i);
                                return;
                              }
                              if (val.isNotEmpty && i < _codeLength - 1) {
                                _focusNodes[i + 1].requestFocus();
                              } else if (val.isEmpty && i > 0) {
                                _focusNodes[i - 1].requestFocus();
                              } else if (val.isNotEmpty &&
                                  i == _codeLength - 1) {
                                _passwordFocus.requestFocus();
                              }
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 28),
                TextFormField(
                  controller: _passwordCtrl,
                  focusNode: _passwordFocus,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: 'New password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        color: AppColors.textMuted,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  // Matches the register screen's rule; a shorter minimum here
                  // would let a reset weaken a password below signup's floor.
                  validator: (v) =>
                      v != null && v.length >= 8 ? null : 'Min 8 characters',
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _confirmCtrl,
                  obscureText: _obscure,
                  decoration: const InputDecoration(
                    labelText: 'Confirm new password',
                    prefixIcon: Icon(Icons.lock_outline_rounded),
                  ),
                  validator: (v) =>
                      v == _passwordCtrl.text ? null : "Passwords don't match",
                ),

                const SizedBox(height: 32),
                ExamSaverButton(
                  label: 'Reset password',
                  loading: _loading,
                  onTap: _submit,
                ),
                const SizedBox(height: 20),
                Text(
                  "Can't find it? Check your spam or promotions folder — the "
                  'code expires an hour after it is sent.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textMuted),
                ),
                const SizedBox(height: 20),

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
                Center(
                  child: TextButton(
                    onPressed: () => context.go(AppRoutes.login),
                    child: Text(
                      'Back to sign in',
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
      ),
    );
  }
}
