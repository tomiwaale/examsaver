import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/profile_provider.dart';

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _bioCtrl = TextEditingController();
  final _schoolCtrl = TextEditingController();
  final _courseCtrl = TextEditingController();

  bool _loading = true;
  bool _saving = false;

  // New avatar picked locally (not yet saved)
  Uint8List? _pendingAvatarBytes;
  String? _pendingAvatarExt;
  // Current avatar URL from the server
  String? _currentAvatarUrl;

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    final stats = await ref.read(profileStatsProvider.future);
    if (!mounted) return;
    _bioCtrl.text = stats.bio ?? '';
    _schoolCtrl.text = stats.school ?? '';
    _courseCtrl.text = stats.courseOfStudy ?? '';
    setState(() {
      _currentAvatarUrl = stats.avatarUrl;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _bioCtrl.dispose();
    _schoolCtrl.dispose();
    _courseCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (picked == null || !mounted) return;

    final bytes = await picked.readAsBytes();
    final ext = picked.path.split('.').last.toLowerCase();
    final safeExt = {
          'jpg': 'jpeg',
          'jpeg': 'jpeg',
          'png': 'png',
          'webp': 'webp'
        }[ext] ??
        'jpeg';

    setState(() {
      _pendingAvatarBytes = bytes;
      _pendingAvatarExt = safeExt;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      String? newAvatarUrl;
      String? avatarWarning;

      // Upload avatar first if one was picked
      if (_pendingAvatarBytes != null && _pendingAvatarExt != null) {
        final userId = ref.read(currentUserProvider)!.id;
        try {
          newAvatarUrl = await uploadAvatar(
            userId: userId,
            bytes: _pendingAvatarBytes!,
            extension: _pendingAvatarExt!,
          );
        } on AvatarUploadException catch (error) {
          avatarWarning = error.message;
        }
      }

      await updateProfile(
        ref: ref,
        bio: _bioCtrl.text,
        school: _schoolCtrl.text,
        courseOfStudy: _courseCtrl.text,
        avatarUrl: newAvatarUrl,
      );

      if (!mounted) return;

      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();

      if (avatarWarning != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$avatarWarning Your other profile changes were saved.',
            ),
            backgroundColor: AppColors.warning,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyError(e,
            context: 'save-profile', action: 'save your changes')),
        backgroundColor: AppColors.error,
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = ref.watch(currentUserProvider)?.userMetadata?['display_name']
            as String? ??
        '';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit Profile'),
        actions: [
          TextButton(
            onPressed: _saving || _loading ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Avatar picker ──────────────────────────────────────────
                  Center(
                    child: Stack(
                      children: [
                        GestureDetector(
                          onTap: _pickImage,
                          child: CircleAvatar(
                            radius: 56,
                            backgroundColor:
                                AppColors.primaryLight.withValues(alpha: 0.2),
                            backgroundImage: _pendingAvatarBytes != null
                                ? MemoryImage(_pendingAvatarBytes!)
                                    as ImageProvider
                                : _currentAvatarUrl != null
                                    ? CachedNetworkImageProvider(
                                        _currentAvatarUrl!)
                                    : null,
                            child: (_pendingAvatarBytes == null &&
                                    _currentAvatarUrl == null)
                                ? Text(
                                    name.isNotEmpty
                                        ? name[0].toUpperCase()
                                        : '?',
                                    style: AppTextStyles.displayLarge
                                        .copyWith(color: AppColors.primary),
                                  )
                                : null,
                          ),
                        ),
                        Positioned(
                          bottom: 4,
                          right: 4,
                          child: GestureDetector(
                            onTap: _pickImage,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: AppColors.background, width: 2),
                              ),
                              child: const Icon(Icons.camera_alt_rounded,
                                  color: Colors.white, size: 15),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: _pickImage,
                      child: const Text('Change photo'),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // ── Bio ────────────────────────────────────────────────────
                  const Text('Bio', style: AppTextStyles.labelLarge),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _bioCtrl,
                    maxLines: 3,
                    maxLength: 160,
                    decoration: const InputDecoration(
                      hintText: 'Tell people a little about yourself…',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── School ─────────────────────────────────────────────────
                  const Text('School / University',
                      style: AppTextStyles.labelLarge),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _schoolCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      hintText: 'e.g. University of Lagos',
                      prefixIcon: Icon(Icons.school_rounded),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Course of study ────────────────────────────────────────
                  const Text('Course of Study',
                      style: AppTextStyles.labelLarge),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _courseCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      hintText: 'e.g. Medicine & Surgery',
                      prefixIcon: Icon(Icons.menu_book_rounded),
                    ),
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }
}
