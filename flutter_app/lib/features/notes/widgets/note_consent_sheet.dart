import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';

/// Shown once, before anything is ever recorded.
///
/// Two different risks, one sheet. Recording is often not the student's to
/// authorise — plenty of lecturers forbid it outright, and so do plenty of
/// hospitals. And a recording made on a ward can carry patient names, bed
/// numbers and diagnoses that a student has no lawful basis to hold; redaction
/// on the transcription request removes the most obvious tokens, but the only
/// thing that reliably keeps identifiable data out of our database is the
/// student not saying it.
///
/// Neither is something the app can check, so it says both once, plainly, and
/// gets out of the way.
///
/// Acknowledgement is stamped on `profiles.notes_consent_at`.
class NoteConsentSheet extends StatelessWidget {
  const NoteConsentSheet({super.key});

  /// Returns true when the student has acknowledged — now or previously.
  static Future<bool> ensureAccepted(BuildContext context) async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return false;

    try {
      final row = await client
          .from('profiles')
          .select('notes_consent_at')
          .eq('id', userId)
          .maybeSingle();
      if (row != null && row['notes_consent_at'] != null) return true;
    } catch (_) {
      // Offline, or the column has not shipped yet. Showing the sheet again is
      // a small annoyance; skipping it silently is not a trade worth making.
    }

    if (!context.mounted) return false;
    final accepted = await showModalBottomSheet<bool>(
          context: context,
          backgroundColor: Colors.transparent,
          isScrollControlled: true,
          isDismissible: false,
          enableDrag: false,
          builder: (_) => const NoteConsentSheet(),
        ) ??
        false;

    if (accepted) {
      try {
        await client
            .from('profiles')
            .update({'notes_consent_at': DateTime.now().toUtc().toIso8601String()})
            .eq('id', userId);
      } catch (_) {
        // Failing to record it means they see this again next time, which is
        // the harmless direction to fail in.
      }
    }
    return accepted;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text('Before you record', style: AppTextStyles.headingMedium),
          const SizedBox(height: 16),
          const _Point(
            icon: Icons.rule_rounded,
            title: 'Check you\'re allowed to record',
            body: 'Plenty of lecturers and hospitals say no. Whether this is '
                'permitted where you are is up to you to find out.',
          ),
          const _Point(
            icon: Icons.person_off_rounded,
            title: 'On a ward, skip patient details',
            body: 'Say "the patient" rather than names, and leave out bed and '
                'hospital numbers.',
          ),
          const _Point(
            icon: Icons.mic_off_rounded,
            title: 'Audio is never stored',
            body: 'The recording is transcribed and deleted straight away. '
                'Only the text is kept, and only for you.',
          ),
          const SizedBox(height: 24),
          ExamSaverButton(
            label: 'I understand',
            onTap: () => Navigator.of(context).pop(true),
          ),
          const SizedBox(height: 8),
          ExamSaverButton(
            label: 'Not now',
            variant: ExamSaverButtonVariant.ghost,
            onTap: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}

class _Point extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;

  const _Point({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.surfaceVariant,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: AppColors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTextStyles.labelLarge),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: AppTextStyles.bodySmall
                      .copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
