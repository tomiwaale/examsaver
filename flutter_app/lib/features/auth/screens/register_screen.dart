import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl_phone_field/intl_phone_field.dart';
import '../../../core/router/app_router.dart';
import '../../../core/services/funnel.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/utils/error_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../referrals/services/pending_referral.dart';
import '../providers/auth_provider.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  // Prefilled when the user arrived from an invite link (/join/:code), so the
  // common path is "confirm, don't type".
  final _referralCtrl = TextEditingController(text: PendingReferral.code ?? '');

  /// Holds the complete E.164 number produced by IntlPhoneField (e.g. +2348012345678).
  /// Updated on every keystroke via onChanged.
  String _phoneE164 = '+234';
  bool _obscure = true;
  bool _loading = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _usernameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _referralCtrl.dispose();
    super.dispose();
  }

  /// Suggest a username from the display name (lowercase, strip spaces/special chars).
  void _suggestUsername(String name) {
    if (_usernameCtrl.text.isNotEmpty) return;
    final suggestion = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]'), '')
        .substring(0, name.length.clamp(0, 20));
    _usernameCtrl.text = suggestion;
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    if (_phoneE164.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid phone number')),
      );
      return;
    }
    setState(() => _loading = true);
    try {
      final username = _usernameCtrl.text.trim();
      final email = _emailCtrl.text.trim();
      final referralCode = _referralCtrl.text.trim().toUpperCase();
      final needsEmailVerification =
          await ref.read(authProvider.notifier).signUp(
                email: email,
                password: _passwordCtrl.text,
                displayName: _nameCtrl.text.trim(),
                phone: _phoneE164,
                username: username.isNotEmpty ? username : null,
                referralCode: referralCode.isNotEmpty ? referralCode : null,
              );
      Funnel.track(
          'signup_submitted', {'needs_verification': needsEmailVerification});
      await OnboardingService.markCompleted();
      if (mounted) {
        // Supabase withheld the session pending confirmation — the code is
        // already in their inbox, so no resend on arrival.
        context.go(needsEmailVerification
            ? '${AppRoutes.verifyEmail}?email=${Uri.encodeComponent(email)}'
            : AppRoutes.firstRun);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyAuthError(e, context: 'register')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 24),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('ONBOARDING • STEP 03', style: AppTextStyles.overline),
                    Text('75%', style: AppTextStyles.overline),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: const LinearProgressIndicator(
                    value: 0.75,
                    minHeight: 4,
                    backgroundColor: AppColors.surfaceVariant,
                    valueColor: AlwaysStoppedAnimation(AppColors.accent),
                  ),
                ),
                const SizedBox(height: 36),
                const Text('Create your\naccount',
                    style: AppTextStyles.displayMedium),
                const SizedBox(height: 8),
                Text(
                  'Join thousands of students levelling up their study game.',
                  style: AppTextStyles.bodyMedium
                      .copyWith(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 36),
                // Name
                TextFormField(
                  controller: _nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Full Name',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                  onChanged: _suggestUsername,
                  validator: (v) =>
                      v == null || v.isEmpty ? 'Enter your name' : null,
                ),
                const SizedBox(height: 16),
                // Username
                TextFormField(
                  controller: _usernameCtrl,
                  keyboardType: TextInputType.text,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                    prefixIcon: Icon(Icons.alternate_email_rounded),
                    helperText:
                        '3–20 characters, letters, numbers, underscores',
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return 'Choose a username';
                    }
                    if (v.trim().length < 3) {
                      return 'At least 3 characters';
                    }
                    if (v.trim().length > 20) {
                      return 'Max 20 characters';
                    }
                    if (!RegExp(r'^[a-z0-9_]+$').hasMatch(v.trim())) {
                      return 'Only lowercase letters, numbers, underscores';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                // Email
                TextFormField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email Address',
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                  validator: (v) => v != null && v.contains('@')
                      ? null
                      : 'Enter a valid email',
                ),
                const SizedBox(height: 16),
                // Password
                TextFormField(
                  controller: _passwordCtrl,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: 'Password',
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
                  validator: (v) =>
                      v != null && v.length >= 8 ? null : 'Min 8 characters',
                ),
                const SizedBox(height: 16),
                // Phone number — IntlPhoneField outputs E.164 automatically
                IntlPhoneField(
                  initialCountryCode: 'NG',
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Phone Number',
                    helperText:
                        'Used for account verification & friend discovery',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (phone) {
                    setState(() => _phoneE164 = phone.completeNumber);
                  },
                  validator: (phone) {
                    if (phone == null || phone.number.trim().isEmpty) {
                      return 'Enter your phone number';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                // Referral code — optional, and never blocking. An unknown code
                // is ignored server-side (attach_referral), so validating it
                // here would only invent a way to fail signup over a typo.
                TextFormField(
                  controller: _referralCtrl,
                  textCapitalization: TextCapitalization.characters,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Referral code (optional)',
                    prefixIcon: Icon(Icons.card_giftcard_rounded),
                    helperText: "Got a code from a friend? Add it here.",
                  ),
                ),
                const SizedBox(height: 32),
                ExamSaverButton(
                  label: 'Create Account',
                  loading: _loading,
                  onTap: _register,
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'Already have an account? ',
                      style: AppTextStyles.bodyMedium
                          .copyWith(color: AppColors.textSecondary),
                    ),
                    GestureDetector(
                      onTap: () => context.go(AppRoutes.login),
                      child: Text(
                        'Sign in',
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
