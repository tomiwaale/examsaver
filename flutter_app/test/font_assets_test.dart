import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the font payload, which is the single biggest thing in the download.
///
/// Background: the UI used to be set in SF Pro, whose files were gitignored —
/// Apple's licence does not cover redistributing them — while pubspec.yaml
/// still declared them. That builds on the machine holding the local copies
/// and dies everywhere else with `unable to locate asset entry in
/// pubspec.yaml`, so no clean checkout could build the web app. Alongside it,
/// `assets/fonts/` was listed as an asset *directory* as well, which bundled
/// three faces nothing had ever declared. Fonts were 61MB of a 101MB bundle.
///
/// A font declared but missing on disk needs no test: asset bundling fails
/// first, so `flutter test` itself cannot start. The two mistakes that *do*
/// pass silently are the ones below — a font that ships without ever being
/// rendered, and a face that quietly comes back at full size.
void main() {
  final pubspec = File('pubspec.yaml').readAsStringSync();

  // Good enough for a flat `- asset: path` list; a real YAML parser is not
  // worth a dependency for one file we control.
  final declared = RegExp(r'^\s*-\s*asset:\s*(\S+)\s*$', multiLine: true)
      .allMatches(pubspec)
      .map((m) => m.group(1)!)
      .where((p) => p.startsWith('assets/fonts/'))
      .toSet();

  test('the families the app renders in are all declared', () {
    // AppTextStyles.bodyFont / displayFont, plus the offline banner's Nunito.
    for (final family in ['Inter-', 'InterDisplay-', 'Nunito-']) {
      expect(
        declared.any((p) => p.contains(family)),
        isTrue,
        reason: 'no $family face is declared in pubspec.yaml',
      );
    }
  });

  test('no font ships without being declared', () {
    final onDisk = Directory('assets/fonts')
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => p.endsWith('.ttf') || p.endsWith('.otf'))
        .toSet();

    final undeclared = onDisk.difference(declared).toList()..sort();
    expect(
      undeclared,
      isEmpty,
      reason: 'present in assets/fonts/ but declared nowhere. Undeclared '
          'faces still shipped while assets/fonts/ was an asset directory; '
          'if that line ever comes back, this is 6MB a student downloads and '
          'never sees:\n${undeclared.join('\n')}',
    );
  });

  test('the shipped faces stay subsetted', () {
    // scripts/subset_fonts.py takes each Inter face to roughly 170KB. A face
    // back at full size means someone dropped in an upstream build and skipped
    // the script — ~250KB of extra download each, for scripts we never render.
    for (final path in declared.where((p) => p.contains('Inter'))) {
      final file = File(path);
      if (!file.existsSync()) continue;
      expect(
        file.lengthSync(),
        lessThan(250 * 1024),
        reason: '$path looks un-subsetted; run scripts/subset_fonts.py',
      );
    }
  });
}
