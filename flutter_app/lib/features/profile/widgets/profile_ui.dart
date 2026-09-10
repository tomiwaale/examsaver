/// Building blocks shared by the two profile screens — your own Profile tab
/// and the page you land on when you tap someone else.
///
/// They looked like two unrelated screens before: one centred everything on a
/// flat background, the other stacked a white block under an AppBar. Both now
/// open with the same gradient hero and lay their content out in the same
/// cards, so moving between them feels like the same app.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';

/// Corner radius shared by every card below a hero.
const double kProfileCardRadius = 20;

/// Circular avatar backed by [url], falling back to the first letter of [name].
class ProfileAvatar extends StatelessWidget {
  final String? url;
  final String name;
  final double radius;

  /// Ring drawn around the avatar — used on the gradient hero, where a bare
  /// circle would blend into the indigo behind it.
  final Color? ringColor;

  const ProfileAvatar({
    super.key,
    required this.name,
    required this.radius,
    this.url,
    this.ringColor,
  });

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();

    final avatar = CircleAvatar(
      radius: radius,
      backgroundColor: ringColor != null
          ? Colors.white.withValues(alpha: 0.22)
          : AppColors.primaryLight.withValues(alpha: 0.2),
      backgroundImage: url != null ? CachedNetworkImageProvider(url!) : null,
      child: url == null
          ? Text(
              initial,
              style: TextStyle(
                fontFamily: AppTextStyles.displayFont,
                fontSize: radius * 0.85,
                fontWeight: FontWeight.w800,
                color: ringColor != null ? Colors.white : AppColors.primary,
              ),
            )
          : null,
    );

    if (ringColor == null) return avatar;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: ringColor!.withValues(alpha: 0.25),
      ),
      child: avatar,
    );
  }
}

/// One value/label pair on the hero's stat rail.
class ProfileStat {
  final String value;
  final String label;
  final IconData icon;

  const ProfileStat({
    required this.value,
    required this.label,
    required this.icon,
  });
}

/// Translucent rail of stats sitting on the gradient hero.
class ProfileStatRail extends StatelessWidget {
  final List<ProfileStat> stats;
  const ProfileStatRail({super.key, required this.stats});

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < stats.length; i++) {
      if (i > 0) {
        children.add(Container(
          width: 1,
          height: 28,
          color: Colors.white.withValues(alpha: 0.18),
        ));
      }
      children.add(Expanded(child: _RailItem(stat: stats[i])));
    }

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(kProfileCardRadius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Row(children: children),
    );
  }
}

class _RailItem extends StatelessWidget {
  final ProfileStat stat;
  const _RailItem({required this.stat});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(stat.icon, size: 14, color: Colors.white.withValues(alpha: 0.8)),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                stat.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.headingSmall.copyWith(color: Colors.white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          stat.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.caption
              .copyWith(color: Colors.white.withValues(alpha: 0.72)),
        ),
      ],
    );
  }
}

/// The gradient block both profile screens open with.
///
/// It paints behind the status bar, so callers must not wrap it in a
/// [SafeArea] — it insets its own content instead.
class ProfileHero extends StatelessWidget {
  final String name;
  final String? handle;

  /// Tapping the handle — used on your own profile, where the handle slot
  /// doubles as the "set a username" prompt until you have one.
  final VoidCallback? onHandleTap;

  /// Sits beside the handle, dot-separated. Your own signed-in email.
  final String? email;
  final String? subtitle;
  final String? bio;
  final String? avatarUrl;

  /// Top-row controls: a back button on the left, icon buttons on the right.
  final Widget? leading;
  final List<Widget> actions;

  /// Small chip beside the name — the plan badge on your own profile.
  final Widget? badge;

  /// Tapped on the avatar itself (photo change on your own profile).
  final Widget? avatarOverlay;

  final List<ProfileStat> stats;

  /// Buttons or pills below the stat rail.
  final Widget? footer;

  const ProfileHero({
    super.key,
    required this.name,
    required this.stats,
    this.handle,
    this.onHandleTap,
    this.email,
    this.subtitle,
    this.bio,
    this.avatarUrl,
    this.leading,
    this.actions = const [],
    this.badge,
    this.avatarOverlay,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, topInset + 6, 20, 24),
      decoration: const BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                if (leading != null) leading!,
                const Spacer(),
                ...actions,
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  ProfileAvatar(
                    name: name,
                    url: avatarUrl,
                    radius: 36,
                    ringColor: Colors.white,
                  ),
                  if (avatarOverlay != null)
                    Positioned(bottom: 0, right: 0, child: avatarOverlay!),
                ],
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.headingMedium
                                .copyWith(color: Colors.white),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 8),
                          badge!,
                        ],
                      ],
                    ),
                    if (handle != null || email != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          if (handle != null)
                            Flexible(
                              child: GestureDetector(
                                onTap: onHandleTap,
                                child: Text(
                                  handle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.bodySmall.copyWith(
                                    color:
                                        Colors.white.withValues(alpha: 0.88),
                                    decoration: onHandleTap == null
                                        ? null
                                        : TextDecoration.underline,
                                    decorationColor:
                                        Colors.white.withValues(alpha: 0.6),
                                  ),
                                ),
                              ),
                            ),
                          if (handle != null && email != null)
                            Text(
                              '  ·  ',
                              style: AppTextStyles.bodySmall.copyWith(
                                  color: Colors.white.withValues(alpha: 0.5)),
                            ),
                          if (email != null)
                            Flexible(
                              child: Text(
                                email!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.caption.copyWith(
                                    color:
                                        Colors.white.withValues(alpha: 0.65)),
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (subtitle != null) ...[
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Icon(Icons.school_rounded,
                              size: 13,
                              color: Colors.white.withValues(alpha: 0.7)),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.caption.copyWith(
                                  color: Colors.white.withValues(alpha: 0.7)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (bio != null && bio!.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              bio!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodySmall.copyWith(
                color: Colors.white.withValues(alpha: 0.85),
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: 18),
          ProfileStatRail(stats: stats),
          if (footer != null) ...[
            const SizedBox(height: 14),
            footer!,
          ],
        ],
      ),
    );
  }
}

/// Round translucent icon button for the hero's top row.
class HeroIconButton extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback onTap;

  const HeroIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: Colors.white.withValues(alpha: 0.16),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, color: Colors.white, size: 20),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: tooltip == null
          ? button
          : Tooltip(message: tooltip!, child: button),
    );
  }
}

/// White card used for every section under a hero.
class ProfileCard extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;

  const ProfileCard({
    super.key,
    required this.child,
    this.title,
    this.trailing,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(kProfileCardRadius),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(title!, style: AppTextStyles.labelLarge),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    );
  }
}

/// Small caps heading that introduces a group of menu rows.
class ProfileSectionLabel extends StatelessWidget {
  final String text;
  const ProfileSectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(text.toUpperCase(),
          style: AppTextStyles.overline
              .copyWith(color: AppColors.textMuted)),
    );
  }
}

/// A card of related menu rows, hair-lined between entries.
class ProfileMenuGroup extends StatelessWidget {
  final List<Widget> rows;
  const ProfileMenuGroup({super.key, required this.rows});

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) {
        children.add(const Padding(
          padding: EdgeInsets.only(left: 58),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ));
      }
      children.add(rows[i]);
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(kProfileCardRadius),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

/// One tappable row inside a [ProfileMenuGroup].
class ProfileMenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Tint for the icon tile; also colours the label when [danger] is set.
  final Color? color;
  final bool danger;

  /// Chip on the right — the live plan name on the subscription row.
  final Widget? trailing;

  const ProfileMenuRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.danger = false,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final tint = color ?? AppColors.primary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: tint, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: AppTextStyles.labelLarge.copyWith(
                    color: danger ? AppColors.error : AppColors.textPrimary,
                  ),
                ),
              ),
              if (trailing != null) ...[trailing!, const SizedBox(width: 6)],
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.textMuted, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded pill used for plan badges and the streak-freeze control.
class ProfilePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  /// Pills on the gradient hero need light-on-dark treatment.
  final bool onGradient;

  const ProfilePill({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
    this.onGradient = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = onGradient ? Colors.white : color;
    final bg = onGradient
        ? Colors.white.withValues(alpha: 0.18)
        : color.withValues(alpha: 0.12);

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: onGradient
              ? Colors.white.withValues(alpha: 0.28)
              : color.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontFamily: AppTextStyles.bodyFont,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return pill;
    return GestureDetector(onTap: onTap, child: pill);
  }
}
