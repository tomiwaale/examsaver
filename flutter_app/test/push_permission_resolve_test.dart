import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:examsaver/core/services/notification_service_native.dart';
import 'package:examsaver/core/services/push_permission.dart';

/// Android has no "not asked yet" — firebase_messaging reports a fresh
/// Android 13+ install as denied. Permission used to be requested at signup,
/// which hid that. Now the ask waits for the first finished quiz, and without
/// this mapping no Android user would ever see it.
void main() {
  PushPermission resolve(
    AuthorizationStatus status, {
    bool android = true,
    bool requested = false,
  }) =>
      NotificationService.resolvePermission(
        status,
        isAndroid: android,
        requestedBefore: requested,
      );

  test('an Android device that was never asked can still be asked', () {
    expect(resolve(AuthorizationStatus.denied), PushPermission.prompt);
  });

  test('once asked, an Android denial is a denial', () {
    expect(
      resolve(AuthorizationStatus.denied, requested: true),
      PushPermission.denied,
    );
  });

  test('iOS reports denial truthfully, asked or not', () {
    expect(
      resolve(AuthorizationStatus.denied, android: false),
      PushPermission.denied,
    );
    expect(
      resolve(AuthorizationStatus.notDetermined, android: false),
      PushPermission.prompt,
    );
  });

  test('granted and provisional are both granted', () {
    expect(resolve(AuthorizationStatus.authorized), PushPermission.granted);
    expect(resolve(AuthorizationStatus.provisional, android: false),
        PushPermission.granted);
  });
}
