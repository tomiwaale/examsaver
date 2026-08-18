// Platform-level permission to show notifications, which sits above the in-app
// preference toggles: a user can have every toggle on and still receive
// nothing because the browser or OS is blocking us.
//
// It matters most on the web. Once a site is denied, the browser answers
// `Notification.requestPermission()` with "denied" without ever showing a
// prompt, so the app can't ask again — only the user can undo it in browser
// settings, and only if we tell them where to look.

enum PushPermission {
  /// Notifications are allowed.
  granted,

  /// Blocked. Asking again is a no-op; the user has to change it themselves.
  denied,

  /// Never answered — asking will still show the prompt.
  prompt,

  /// No notification support at all (e.g. an insecure origin, or iOS Safari
  /// before the site is added to the Home Screen).
  unsupported,
}

/// Instructions for undoing a block, worded for the platform the user is
/// actually on — the steps differ per browser and are impossible to guess.
class PushPermissionHelp {
  final String title;
  final List<String> steps;

  /// Whether the platform lets the app open the relevant settings screen, so
  /// the UI can offer a button instead of asking the user to navigate.
  final bool canOpenSettings;

  const PushPermissionHelp({
    required this.title,
    required this.steps,
    this.canOpenSettings = false,
  });
}
