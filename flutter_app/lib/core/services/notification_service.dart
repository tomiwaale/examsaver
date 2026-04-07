// Conditional export: native (mobile/desktop) vs web stub.
// All imports of NotificationService go through this file.
export 'notification_service_native.dart'
    if (dart.library.html) 'notification_service_web.dart';
