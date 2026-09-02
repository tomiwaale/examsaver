import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../constants/app_constants.dart';
import 'notification_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Android WorkManager background tick — runs in a fresh isolate with no app
// state, so Supabase must be (re-)initialized before it can be used, same as
// _firebaseBackgroundHandler does for Firebase in notification_service_native.
@pragma('vm:entry-point')
Future<void> _widgetBackgroundCallback(Uri? uri) async {
  try {
    // Loads the session already persisted by the foreground app; this isolate
    // never signs in on its own. Throws if some other init already ran in
    // this isolate — safe to ignore, same as main()'s own Firebase init.
    await Supabase.initialize(
      url: AppConstants.supabaseUrl,
      anonKey: AppConstants.supabaseAnonKey,
    );
  } catch (_) {}
  await HomeWidgetBridge.syncNow();
}

/// Bridges streak + practice-question data into the iOS/Android home-screen
/// widget's shared storage, and turns a widget tap back into an app route.
///
/// Static, not Riverpod-dependent — mirrors [NotificationService]'s shape so
/// it can be called from other static services (e.g. `onStreakUpdated`)
/// without threading a `WidgetRef` through them. `home_widget` has no web
/// implementation, so every entry point below is a no-op on web.
class HomeWidgetBridge {
  HomeWidgetBridge._();

  /// Keep in sync with the `com.apple.security.application-groups`
  /// entitlement on both the Runner and widget-extension targets.
  static const _appGroupId = 'group.com.examsaverapp.app.widget';

  static const _keyStreak = 'widget_streak';
  static const _keyStudiedToday = 'widget_studied_today';
  static const _keyQuestionSetId = 'widget_question_set_id';
  static const _keyMaterialId = 'widget_material_id';
  static const _keyMaterialTitle = 'widget_material_title';
  static const _keyQuestionIndex = 'widget_question_index';
  static const _keyQuestionText = 'widget_question_text';
  static const _keyQuestionOptions = 'widget_question_options'; // JSON string
  static const _keyLastSyncedAt = 'widget_last_synced_at';

  // home_widget resolves a bare `androidName` as `<packageName>.<name>` —
  // that breaks for a receiver in a subpackage, so updateWidget/
  // requestPinWidget need the fully-qualified name instead. The bare name
  // is still fine for the `isAndroidWidgetPinned` substring check below.
  static const _androidWidgetClassName = 'ExamSaverGlanceWidgetReceiver';
  static const _androidWidgetQualifiedName =
      'com.examsaverapp.app.widget.ExamSaverGlanceWidgetReceiver';
  static const _iosWidgetName = 'ExamSaverWidget';

  static bool _initialized = false;

  /// Sets the iOS App Group and starts listening for widget taps. Call once
  /// at app startup, before the first [syncNow].
  static Future<void> init() async {
    if (kIsWeb || _initialized) return;
    _initialized = true;

    try {
      await HomeWidget.setAppGroupId(_appGroupId);

      HomeWidget.widgetClicked.listen(_handleWidgetUri);
      final initialUri = await HomeWidget.initiallyLaunchedFromHomeWidget();
      if (initialUri != null) _handleWidgetUri(initialUri);

      // iOS refreshes its widget via TimelineProvider on its own OS-managed
      // schedule; only Android needs an app-side periodic tick.
      if (Platform.isAndroid) {
        await HomeWidget.registerInteractivityCallback(
          _widgetBackgroundCallback,
        );
      }
    } catch (e) {
      debugPrint('[HomeWidgetBridge] init failed: $e');
    }
  }

  /// Fetches the latest streak + a practice question and pushes them into
  /// widget storage, then asks the OS to refresh the widget.
  ///
  /// [streak]/[studiedToday] let a caller that already knows the fresh
  /// values (e.g. right after a practice session) skip an extra read;
  /// omitted, they're fetched fresh from `profiles`. Best-effort: any
  /// failure here must never surface to the user or affect navigation.
  static Future<void> syncNow({int? streak, bool? studiedToday}) async {
    if (kIsWeb) return;
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;
      final sb = Supabase.instance.client;

      var resolvedStreak = streak;
      var resolvedStudiedToday = studiedToday;
      if (resolvedStreak == null) {
        final profile = await sb
            .from('profiles')
            .select('streak, streak_last_date')
            .eq('id', userId)
            .single();
        resolvedStreak = (profile['streak'] as int?) ?? 0;

        final lastDateRaw = profile['streak_last_date'] as String?;
        final lastDate =
            lastDateRaw == null ? null : DateTime.tryParse(lastDateRaw);
        final today = DateTime.now();
        resolvedStudiedToday = lastDate != null &&
            lastDate.year == today.year &&
            lastDate.month == today.month &&
            lastDate.day == today.day;
      }

      final rows = await sb
          .rpc('get_random_practice_question', params: {'p_user_id': userId});
      final row = (rows as List).isEmpty
          ? null
          : Map<String, dynamic>.from(rows.first as Map);

      await Future.wait([
        HomeWidget.saveWidgetData<int>(_keyStreak, resolvedStreak),
        HomeWidget.saveWidgetData<bool>(
            _keyStudiedToday, resolvedStudiedToday ?? false),
        HomeWidget.saveWidgetData<String>(
            _keyQuestionSetId, row?['study_set_id'] as String?),
        HomeWidget.saveWidgetData<String>(
            _keyMaterialId, row?['material_id'] as String?),
        HomeWidget.saveWidgetData<String>(
            _keyMaterialTitle, row?['material_title'] as String?),
        HomeWidget.saveWidgetData<int>(
            _keyQuestionIndex, row?['question_index'] as int?),
        HomeWidget.saveWidgetData<String>(
            _keyQuestionText, row?['question'] as String?),
        HomeWidget.saveWidgetData<String>(
          _keyQuestionOptions,
          row == null ? null : jsonEncode(row['options']),
        ),
        HomeWidget.saveWidgetData<String>(
            _keyLastSyncedAt, DateTime.now().toIso8601String()),
      ]);

      await HomeWidget.updateWidget(
        iOSName: _iosWidgetName,
        qualifiedAndroidName: _androidWidgetQualifiedName,
      );
    } catch (e) {
      debugPrint('[HomeWidgetBridge] syncNow failed: $e');
    }
  }

  static const _promptDismissedKey = 'widget_prompt_dismissed';

  /// Whether the "add widget" prompt should be offered: Android only (iOS has
  /// no API to trigger a widget add, so that platform gets an instructional
  /// screen instead — not built yet), the user has an active streak (so the
  /// pitch — "don't lose it" — is concrete rather than hypothetical), the
  /// launcher supports a programmatic pin request, the user hasn't already
  /// pinned the widget, and they haven't dismissed the prompt before.
  static Future<bool> shouldShowAddWidgetPrompt() async {
    if (!Platform.isAndroid) return false;
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return false;

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_promptDismissedKey) ?? false) return false;

      final profile = await Supabase.instance.client
          .from('profiles')
          .select('streak')
          .eq('id', userId)
          .single();
      if (((profile['streak'] as int?) ?? 0) < 1) return false;

      final supported = await HomeWidget.isRequestPinWidgetSupported();
      if (supported != true) return false;

      return !(await isAndroidWidgetPinned());
    } catch (e) {
      debugPrint('[HomeWidgetBridge] shouldShowAddWidgetPrompt failed: $e');
      return false;
    }
  }

  /// True if an instance of the ExamSaver widget is already on a home screen.
  static Future<bool> isAndroidWidgetPinned() async {
    try {
      final installed = await HomeWidget.getInstalledWidgets();
      return installed.any(
        (w) => w.androidClassName?.contains(_androidWidgetClassName) ?? false,
      );
    } catch (e) {
      debugPrint('[HomeWidgetBridge] isAndroidWidgetPinned failed: $e');
      return false;
    }
  }

  /// Triggers the OS "add to home screen" flow for the Glance widget.
  static Future<void> requestPinAndroidWidget() async {
    try {
      await HomeWidget.requestPinWidget(
        qualifiedAndroidName: _androidWidgetQualifiedName,
      );
    } catch (e) {
      debugPrint('[HomeWidgetBridge] requestPinAndroidWidget failed: $e');
    }
  }

  /// Records that the user dismissed the prompt, so it isn't shown again.
  static Future<void> dismissAddWidgetPrompt() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_promptDismissedKey, true);
  }

  /// Turns a widget-tap URI (`examsaver://practice?setId=...&studySetId=...`)
  /// into an app route, reusing [NotificationService]'s existing
  /// cold-start-safe dispatcher instead of a second pending-route mechanism.
  static void _handleWidgetUri(Uri? uri) {
    if (uri == null) return;
    final materialId = uri.queryParameters['setId'];
    if (materialId == null) return;

    final studySetId = uri.queryParameters['studySetId'];
    final route = studySetId == null
        ? '/practice/mcq/$materialId'
        : '/practice/mcq/$materialId?studySetId=$studySetId';
    NotificationService.navigate(route);
  }
}
