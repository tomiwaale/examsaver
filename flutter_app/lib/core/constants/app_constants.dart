import 'package:flutter/foundation.dart';

class AppConstants {
  AppConstants._();

  static const String appName = 'Quizify';
  static const String appTagline = 'Study smarter, not harder.';

  // Supabase — replace with your actual project URL and anon key
  // Format: https://your-project-ref.supabase.co
  static const String supabaseUrl = 'https://creddpmsvklrcpoyflqy.supabase.co';
  static const String supabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImNyZWRkcG1zdmtscmNwb3lmbHF5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzQ0NTA5NjksImV4cCI6MjA5MDAyNjk2OX0.YLagHwrJ1gvwlABOJ1UfuhStyXUeyzGbjioekvga6Rw';

  // Backend API
  // Defaults:
  // - Debug:             http://10.0.2.2:8000
  // - Release:           https://giving-courtesy-production.up.railway.app
  //
  // Override anytime with:
  // flutter run --dart-define=API_BASE_URL=http://<your-machine-local-ip>:8000
  // flutter run --dart-define=API_BASE_URL=https://giving-courtesy-production.up.railway.app
  static const String _localApiBaseUrl = 'http://10.0.2.2:8000';
  static const String _liveApiBaseUrl =
      'https://giving-courtesy-production.up.railway.app';
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: kReleaseMode ? _liveApiBaseUrl : _localApiBaseUrl,
  );
  static const String apiVersion = '/api/v1';

  // Supabase Storage buckets
  static const String documentsBucket = 'documents';
  static const String avatarsBucket = 'avatars';

  // Spaced Repetition — SM-2 intervals (in days)
  static const Map<String, int> srIntervals = {
    'again': 0,   // < 1 min — re-queued immediately
    'hard': 1,
    'good': 3,
    'easy': 7,
  };

  // Study generation limits (MVP)
  static const int maxMcqCount = 20;
  static const int maxFlashcardCount = 50;
  static const int maxFillBlankCount = 20;

  // Pagination
  static const int pageSize = 20;

  // Streak
  static const int streakGracePeriodHours = 26;
}
