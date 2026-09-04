class AppConstants {
  AppConstants._();

  static const String appName = 'ExamSaver';
  static const String appTagline = 'Study smarter, not harder.';

  /// Shown in Settings and attached to every feedback submission so a bug
  /// report says which build it came from. Bump on release.
  static const String appVersion = '1.0.0';

  // Supabase — replace with your actual project URL and anon key
  // Format: https://your-project-ref.supabase.co
  static const String supabaseUrl = 'https://creddpmsvklrcpoyflqy.supabase.co';
  static const String supabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImNyZWRkcG1zdmtscmNwb3lmbHF5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzQ0NTA5NjksImV4cCI6MjA5MDAyNjk2OX0.YLagHwrJ1gvwlABOJ1UfuhStyXUeyzGbjioekvga6Rw';

  // Backend API
  // Default:
  // - All app modes: https://giving-courtesy-production.up.railway.app
  //
  // Override anytime with:
  // flutter run --dart-define=API_BASE_URL=http://<your-machine-local-ip>:8000
  // flutter build apk --dart-define=API_BASE_URL=https://giving-courtesy-production.up.railway.app
  static const String _liveApiBaseUrl =
      'https://giving-courtesy-production.up.railway.app';
  static const String _overrideApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );
  static String get apiBaseUrl {
    if (_overrideApiBaseUrl.isNotEmpty) return _overrideApiBaseUrl;
    return _liveApiBaseUrl;
  }

  static const String apiVersion = '/api/v1';

  // Flutterwave — used for web inline checkout (replace with your live public key)
  static const String flutterwavePublicKey = String.fromEnvironment(
    'FLUTTERWAVE_PUBLIC_KEY',
    defaultValue: 'FLWPUBK_TEST-XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX-X',
  );

  // Legal — update these to match your deployed admin domain
  static const String privacyPolicyUrl = 'https://examsaverapp.com/privacy';
  static const String termsOfServiceUrl = 'https://examsaverapp.com/terms';
  static const String supportUrl = 'https://examsaverapp.com/support';

  // App deep-link/web host — where shared room links point. Kept in the app so
  // the link is correct regardless of what the backend returns.
  static const String appWebBaseUrl = 'https://app.examsaverapp.com';

  /// Public URL for joining a quiz room by its share token.
  static String roomShareUrl(String shareToken) =>
      '$appWebBaseUrl/room/$shareToken';

  // Supabase Storage buckets
  static const String documentsBucket = 'documents';
  static const String avatarsBucket = 'avatars';

  // Spaced Repetition — SM-2 intervals (in days)
  static const Map<String, int> srIntervals = {
    'again': 0, // < 1 min — re-queued immediately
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
