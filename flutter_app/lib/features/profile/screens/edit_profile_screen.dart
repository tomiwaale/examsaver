import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/dicebear_avatar.dart';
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

  // Generated avatar chosen locally (not yet saved). A photo and a style are
  // mutually exclusive — picking one clears the other.
  String? _pendingStyleId;

  /// Seed behind every preview on this screen. Starts from the user's id so
  /// the styles first render the same face signup gave them; Shuffle rerolls
  /// it, which redraws all six previews at once.
  late String _seed;

  @override
  void initState() {
    super.initState();
    _seed = defaultDicebearSeed(ref.read(currentUserProvider)?.id ?? '');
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

  void _selectStyle(String styleId) {
    setState(() {
      _pendingStyleId = styleId;
      _pendingAvatarBytes = null;
      _pendingAvatarExt = null;
    });
  }

  /// What the big circle shows: an unsaved photo, then an unsaved style, then
  /// whatever is already on the profile, and finally nothing (initial letter).
  ImageProvider? get _previewImage {
    if (_pendingAvatarBytes != null) return MemoryImage(_pendingAvatarBytes!);
    if (_pendingStyleId != null) {
      return CachedNetworkImageProvider(
          dicebearPngUrl(style: _pendingStyleId!, seed: _seed));
    }
    if (_currentAvatarUrl != null) {
      return CachedNetworkImageProvider(_currentAvatarUrl!);
    }
    return null;
  }

  /// Identity of the current preview, so [AnimatedSwitcher] knows when the
  /// face actually changed.
  String get _previewKey {
    if (_pendingAvatarBytes != null) {
      return 'photo:${_pendingAvatarBytes!.length}';
    }
    if (_pendingStyleId != null) return 'style:$_pendingStyleId:$_seed';
    return 'current:${_currentAvatarUrl ?? 'none'}';
  }

  /// Rerolls the seed. With no style chosen yet this also picks the default
  /// one, so the button does something visible on first tap.
  void _shuffle() {
    setState(() {
      _seed = const Uuid().v4();
      _pendingStyleId ??= kDefaultDicebearStyle;
      _pendingAvatarBytes = null;
      _pendingAvatarExt = null;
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
      _pendingStyleId = null;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      String? newAvatarUrl;
      String? avatarWarning;

      // Store the new avatar first if one was picked — either an uploaded
      // photo or a generated style, never both.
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
      } else if (_pendingStyleId != null) {
        final userId = ref.read(currentUserProvider)!.id;
        try {
          newAvatarUrl = await generateDicebearAvatar(
            userId: userId,
            style: _pendingStyleId!,
            seed: _seed,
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
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            transitionBuilder: (child, animation) =>
                                ScaleTransition(
                              scale: animation,
                              child: FadeTransition(
                                  opacity: animation, child: child),
                            ),
                            child: CircleAvatar(
                              // Keyed so switching photo → style → shuffle
                              // animates instead of swapping in place.
                              key: ValueKey(_previewKey),
                              radius: 56,
                              backgroundColor:
                                  AppColors.primaryLight.withValues(alpha: 0.2),
                              backgroundImage: _previewImage,
                              child: _previewImage == null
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
                      child: const Text('Upload a photo'),
                    ),
                  ),
                  const SizedBox(height: 8),

                  // ── Generated avatars ──────────────────────────────────────
                  Row(
                    children: [
                      const Text('Or pick a look',
                          style: AppTextStyles.labelLarge),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _shuffle,
                        icon: const Icon(Icons.casino_rounded, size: 18),
                        label: const Text('Shuffle'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 96,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      itemCount: kDicebearStyles.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 14),
                      itemBuilder: (context, i) {
                        final style = kDicebearStyles[i];
                        return _StyleOption(
                          label: style.label,
                          // Small previews: the picker shows six at once, and
                          // 96px is all a 28pt circle needs.
                          url: dicebearPngUrl(
                              style: style.id, seed: _seed, size: 96),
                          selected: _pendingStyleId == style.id,
                          onTap: () => _selectStyle(style.id),
                        );
                      },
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

/// One generated-avatar option in the picker row.
class _StyleOption extends StatelessWidget {
  final String label;
  final String url;
  final bool selected;
  final VoidCallback onTap;

  const _StyleOption({
    required this.label,
    required this.url,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            padding: EdgeInsets.all(selected ? 3 : 0),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected
                  ? AppColors.primary.withValues(alpha: 0.25)
                  : Colors.transparent,
            ),
            // CachedNetworkImage rather than CircleAvatar.backgroundImage:
            // the six previews load at once and DiceBear rate-limits raster
            // output, so a throttled one has to say so and offer a retry
            // instead of sitting there as a blank circle forever.
            child: ClipOval(
              child: CachedNetworkImage(
                imageUrl: url,
                width: 56,
                height: 56,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                  width: 56,
                  height: 56,
                  color: AppColors.surfaceVariant,
                  child: const Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
                errorWidget: (_, __, ___) => Container(
                  width: 56,
                  height: 56,
                  color: AppColors.surfaceVariant,
                  child: const Icon(Icons.refresh_rounded,
                      size: 20, color: AppColors.textSecondary),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: selected ? AppColors.primary : AppColors.textSecondary,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
