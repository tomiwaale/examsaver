import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../models/material_model.dart';

/// The look of a material wherever it appears — list row, home card, detail
/// banner.
///
/// These were three near-copies before: the accent colour was computed twice
/// (home and the materials list) and the icon three times, with a different
/// fallback in each (`sticky_note` / `description` / no topic case at all), so
/// one material could show up as a different glyph depending on the screen it
/// was on. Sharing them is what lets the [materialHeroTag] flight work: a Hero
/// only reads as one object moving if both ends already look like that object.

const List<Color> _accents = [
  AppColors.primaryLight,
  AppColors.accent,
  AppColors.info,
  AppColors.success,
  AppColors.warning,
  AppColors.error,
];

/// A stable per-material accent, derived from the id so a given material keeps
/// the same colour across screens and app launches.
Color materialAccentColor(MaterialModel material) {
  final index = material.id.codeUnits.fold(0, (a, b) => a + b);
  return _accents[index % _accents.length];
}

/// The glyph for a material's kind.
IconData materialIcon(MaterialModel material) {
  if (material.isTopic) return Icons.bolt_rounded;
  if (material.isPdf) return Icons.picture_as_pdf_rounded;
  if (material.isImage) return Icons.image_rounded;
  return Icons.sticky_note_2_rounded;
}

/// Full-bleed version of the accent, for the detail screen's banner. Darkening
/// in HSL rather than blending toward black keeps the hue saturated, so the
/// banner still reads as the same colour as the small tile it grew out of.
LinearGradient materialBannerGradient(MaterialModel material) {
  final base = materialAccentColor(material);
  final hsl = HSLColor.fromColor(base);
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      base,
      hsl.withLightness((hsl.lightness - 0.18).clamp(0.0, 1.0)).toColor(),
    ],
  );
}

/// Shared tag for the icon-tile → banner Hero flight.
///
/// Only ONE widget carrying a given tag may be on screen at a time or Hero
/// throws. The home screen used to show a material twice — once under "Keep
/// Going" and again under "Recent Materials" — so only the second list could
/// be tagged; its single "Continue studying" rail lists each material once,
/// and tags them all.
String materialHeroTag(MaterialModel material) => 'material-${material.id}';
