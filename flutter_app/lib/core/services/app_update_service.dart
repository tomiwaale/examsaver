import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import 'notification_service.dart';
import 'update_dialog.dart';

/// What the server thinks of the build that is asking.
///
/// Deliberately three states and no more — the vocabulary is a contract with
/// builds that have already shipped (see migration 096, decision 3). Anything
/// the server sends that does not parse lands on [ok], so a status added later
/// can never brick a build that predates it.
enum AppUpdateVerdict {
  /// Current, or new enough that we say nothing.
  ok,

  /// A newer build exists. Worth a nudge, never a wall.
  optional,

  /// Below the supported floor. This build is refused service until it updates.
  forced,
}

/// One answer from `app_release_status()`.
class AppUpdateStatus {
  const AppUpdateStatus({
    required this.verdict,
    this.latestBuild,
    this.latestVersion,
    this.message,
    this.storeUrl,
  });

  static const ok = AppUpdateStatus(verdict: AppUpdateVerdict.ok);

  /// Reads one `app_release_status()` row. Anything unrecognisable — a null, a
  /// bare scalar, a column that changed type — resolves to [ok] rather than
  /// throwing, so a server-side change can never wedge a shipped build.
  factory AppUpdateStatus.fromRow(Object? row) {
    // A SETOF function with one row arrives as a single-element list.
    final value = (row is List && row.isNotEmpty) ? row.first : row;
    if (value is! Map) return ok;

    return AppUpdateStatus(
      verdict: parseUpdateVerdict(value['status']),
      latestBuild: value['latest_build'] is int
          ? value['latest_build'] as int
          : int.tryParse('${value['latest_build']}'),
      latestVersion: value['latest_version'] as String?,
      message: value['update_message'] as String?,
      storeUrl: value['store_url'] as String?,
    );
  }

  final AppUpdateVerdict verdict;
  final int? latestBuild;
  final String? latestVersion;
  final String? message;
  final String? storeUrl;
}

/// Maps the server's status string onto a verdict, failing open.
///
/// The default arm is the load-bearing one: migration 096 may grow a status
/// this build has never heard of, and the only safe reading of an unknown
/// verdict is "carry on". Never make an unrecognised status block the app.
AppUpdateVerdict parseUpdateVerdict(Object? raw) {
  switch (raw) {
    case 'required':
      return AppUpdateVerdict.forced;
    case 'optional':
      return AppUpdateVerdict.optional;
    default:
      // 'ok', null, or a status invented after this build shipped.
      return AppUpdateVerdict.ok;
  }
}

/// Getting users off an old build, by two routes that cover different problems.
///
/// **Play in-app updates** are the everyday path on Android: Play already knows
/// a newer build exists, downloads it in place, and the user never leaves the
/// app. It needs no server state and no version numbers from us — but it can
/// only ever ask, and it does nothing on web.
///
/// **The release gate** ([check], backed by `public.app_release_status`) is the
/// other half: a row we can change after a bad build has shipped, which is the
/// only lever that reaches a build that is already broken in the wild. It is
/// the only thing that can hard-stop an install.
///
/// Both are best-effort and fail open. An update prompt that cannot be shown is
/// a missed nudge; an update prompt that appears in error — or a check that
/// throws into a cold start — is a broken app. Every failure here is swallowed.
class AppUpdateService {
  AppUpdateService._();

  static SupabaseClient get _db => Supabase.instance.client;

  // ── Build identity ─────────────────────────────────────────────────────────

  static PackageInfo? _info;

  /// Reads the running build's identity once. Safe to call more than once, and
  /// safe to skip — everything below degrades to "say nothing" without it.
  static Future<void> init() async {
    if (_info != null) return;
    try {
      _info = await PackageInfo.fromPlatform();
    } catch (e) {
      debugPrint('[AppUpdate] package info unavailable: $e');
    }
  }

  /// The `+N` from pubspec.yaml's `version:` — Android's versionCode. Null if
  /// [init] has not run or the platform would not say.
  static int? get currentBuild {
    final raw = _info?.buildNumber;
    if (raw == null || raw.isEmpty) return null;
    return int.tryParse(raw);
  }

  /// "1.3.0" — the marketing version, read from the binary rather than kept as
  /// a constant so it cannot drift from what was actually shipped.
  static String get currentVersion => _info?.version ?? '';

  /// "1.3.0 (10)" — for Settings and for the build stamp on bug reports.
  static String get displayVersion {
    final version = _info?.version;
    if (version == null || version.isEmpty) return '';
    final build = _info?.buildNumber ?? '';
    return build.isEmpty ? version : '$version ($build)';
  }

  /// Which row of `app_releases` applies to us. Web has none by design.
  static String? get _platform {
    if (kIsWeb) return null;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      default:
        return null;
    }
  }

  // ── The gate ───────────────────────────────────────────────────────────────

  /// Asks the server what it makes of this build. Returns [AppUpdateStatus.ok]
  /// for anything it cannot answer confidently — no platform, no build number,
  /// no network, a malformed row.
  static Future<AppUpdateStatus> check() async {
    final platform = _platform;
    final build = currentBuild;
    if (platform == null || build == null) return AppUpdateStatus.ok;

    try {
      final rows = await _db.rpc(
        'app_release_status',
        params: {'p_platform': platform, 'p_build': build},
      );
      return AppUpdateStatus.fromRow(rows);
    } catch (e) {
      debugPrint('[AppUpdate] release check failed: $e');
      return AppUpdateStatus.ok;
    }
  }

  // ── Prompting ──────────────────────────────────────────────────────────────

  /// Guards against a second pass while the first is still deciding — cold
  /// start and the first foreground resume can land almost together.
  static bool _busy = false;

  /// True while a prompt of ours is on screen, so a resume behind it cannot
  /// stack a second one.
  static bool _dialogOpen = false;

  /// Cold start / resume entry point. Decides whether to say anything at all,
  /// and picks the gentlest route that works.
  ///
  /// Forced updates always prompt. Optional ones prefer Play's in-place flow
  /// and fall back to our own dialog at most once a day.
  static Future<void> promptIfNeeded() async {
    if (kIsWeb || _busy || _dialogOpen) return;
    _busy = true;
    try {
      await init();

      final status = await check();
      switch (status.verdict) {
        case AppUpdateVerdict.ok:
          // Play may still know about a build the gate has not been told about
          // — a release goes live before anyone updates the row. Costs nothing
          // to ask, and it is throttled like any other optional nudge.
          if (await _shouldNudge(null)) await _tryPlayFlexible();
          break;

        case AppUpdateVerdict.optional:
          if (!await _shouldNudge(status.latestBuild)) break;
          // Play's own flow is strictly nicer when it is available: the update
          // installs without leaving the app. Our dialog is the fallback for
          // sideloaded builds, iOS, and a Play cache that has not caught up.
          if (await _tryPlayFlexible()) break;
          await _showOurDialog(status, forced: false);
          break;

        case AppUpdateVerdict.forced:
          // Immediate mode hands the whole blocking experience to Play, which
          // is better than ours — but it needs an update Play has already
          // noticed AND a release priority set through the Publishing API, so
          // it is often unavailable. Our dialog is the guarantee.
          if (await _tryPlayImmediate()) break;
          await _showOurDialog(status, forced: true);
          break;
      }
    } catch (e) {
      debugPrint('[AppUpdate] prompt failed: $e');
    } finally {
      _busy = false;
    }
  }

  // ── Throttle ───────────────────────────────────────────────────────────────

  static const _lastPromptKey = 'app_update_last_prompt_ms';
  static const _lastPromptBuildKey = 'app_update_last_prompt_build';
  static const _nudgeInterval = Duration(days: 1);

  /// At most one optional nudge a day — and the clock resets when a newer build
  /// appears, so a user who dismissed yesterday's nudge still hears about
  /// today's release. Never consulted for a forced update.
  static Future<bool> _shouldNudge(int? latestBuild) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_lastPromptKey) ?? 0;
      final lastBuild = prefs.getInt(_lastPromptBuildKey);

      final sameBuild = latestBuild == null || latestBuild == lastBuild;
      final recent = DateTime.now().millisecondsSinceEpoch - last <
          _nudgeInterval.inMilliseconds;
      if (sameBuild && recent) return false;

      await prefs.setInt(_lastPromptKey, DateTime.now().millisecondsSinceEpoch);
      if (latestBuild != null) {
        await prefs.setInt(_lastPromptBuildKey, latestBuild);
      }
      return true;
    } catch (e) {
      // No prefs, no throttle record — better to stay quiet than to nag every
      // single resume.
      debugPrint('[AppUpdate] throttle unavailable: $e');
      return false;
    }
  }

  // ── Play in-app updates ────────────────────────────────────────────────────

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Downloads in the background and prompts for a restart when it lands. The
  /// user keeps using the app throughout.
  ///
  /// Returns true only if Play actually took the update on. Every negative —
  /// not Android, sideloaded build, nothing newer published, user declined —
  /// returns false so the caller can fall back.
  static Future<bool> _tryPlayFlexible() async {
    if (!_isAndroid) return false;
    try {
      final info = await InAppUpdate.checkForUpdate();

      // A download from an earlier run may already be sitting there waiting to
      // be installed. Offer that rather than starting again.
      if (info.installStatus == InstallStatus.downloaded) {
        _offerRestart();
        return true;
      }

      if (info.updateAvailability != UpdateAvailability.updateAvailable) {
        return false;
      }
      if (!info.flexibleUpdateAllowed) return false;

      final result = await InAppUpdate.startFlexibleUpdate();
      // The user can decline Play's consent sheet. That is an answer, not a
      // failure — do not fall through to asking them again in our own dialog.
      if (result != AppUpdateResult.success) {
        return result == AppUpdateResult.userDeniedUpdate;
      }

      // Resolves only once the download has finished, which may be minutes
      // later and deep inside a study session.
      _offerRestart();
      return true;
    } catch (e) {
      // Routine, not exceptional: a debug or sideloaded build always lands here
      // because Play has no record of installing it.
      debugPrint('[AppUpdate] Play flexible update unavailable: $e');
      return false;
    }
  }

  /// Installing a downloaded update restarts the app there and then. Doing that
  /// unasked would throw someone out of a quiz mid-question and lose the
  /// attempt, so the download lands quietly and the restart stays the user's
  /// to trigger. If they ignore it, Play installs on the next natural restart.
  static void _offerRestart() {
    final messenger = NotificationService.scaffoldMessengerKey.currentState;
    if (messenger == null) return;

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          duration: const Duration(seconds: 10),
          backgroundColor: AppColors.textPrimary,
          content: const Text(
            'Update downloaded — restart to finish.',
            style: TextStyle(color: Colors.white),
          ),
          action: SnackBarAction(
            label: 'Restart',
            textColor: AppColors.accent,
            onPressed: () {
              InAppUpdate.completeFlexibleUpdate().catchError(
                (Object e) => debugPrint('[AppUpdate] install failed: $e'),
              );
            },
          ),
        ),
      );
  }

  /// Play's blocking full-screen update. Returns false if Play will not run it,
  /// in which case the caller must put up its own wall.
  static Future<bool> _tryPlayImmediate() async {
    if (!_isAndroid) return false;
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability != UpdateAvailability.updateAvailable &&
          info.updateAvailability !=
              UpdateAvailability.developerTriggeredUpdateInProgress) {
        return false;
      }
      if (!info.immediateUpdateAllowed) return false;

      // Unlike the flexible flow, a declined immediate update must NOT end the
      // matter — this build is refused service, so the caller still has to put
      // up the wall. Only an accepted update counts.
      final result = await InAppUpdate.performImmediateUpdate();
      return result == AppUpdateResult.success;
    } catch (e) {
      debugPrint('[AppUpdate] Play immediate update unavailable: $e');
      return false;
    }
  }

  // ── Our own prompt ─────────────────────────────────────────────────────────

  static Future<void> _showOurDialog(
    AppUpdateStatus status, {
    required bool forced,
  }) async {
    final context = NotificationService.navigatorKey.currentContext;
    if (context == null) return;

    _dialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        // A forced prompt is the whole UI until the user updates.
        barrierDismissible: !forced,
        builder: (_) => UpdateDialog(
          forced: forced,
          latestVersion: status.latestVersion,
          message: status.message,
          onUpdate: () => openStore(status.storeUrl),
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  /// Opens the app's store listing. Tries the Play app first so the user lands
  /// in the installed store rather than a browser tab, then the web listing.
  ///
  /// [override] is `app_releases.store_url`, for the day the listing moves.
  static Future<void> openStore([String? override]) async {
    final package = _info?.packageName ?? 'com.examsaverapp.app';
    final targets = <String>[
      if (override != null && override.isNotEmpty) override,
      'market://details?id=$package',
      'https://play.google.com/store/apps/details?id=$package',
    ];

    for (final target in targets) {
      final uri = Uri.tryParse(target);
      if (uri == null) continue;
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } catch (e) {
        debugPrint('[AppUpdate] could not open $target: $e');
      }
    }
  }
}
