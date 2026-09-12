import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/features/notifications/models/app_notification.dart';
import 'package:examsaver/features/notifications/providers/dismissed_notifications.dart';

final noon = DateTime.utc(2024, 6, 1, 12);

NotificationEntry entry(String id, DateTime at) => NotificationEntry(
      id: id,
      icon: Icons.circle,
      accent: const Color(0xFF000000),
      title: id,
      subtitle: '',
      timestamp: at,
      route: null,
      unread: true,
    );

void main() {
  test('a row that was never cleared is kept', () {
    expect(isDismissed(const {}, entry('dm:1', noon)), isFalse);
  });

  test('a row cleared after it arrived stays hidden', () {
    final cleared = {'dm:1': noon.add(const Duration(minutes: 1))};
    expect(isDismissed(cleared, entry('dm:1', noon)), isTrue);
  });

  test('new activity on a cleared subject comes back', () {
    // Same conversation, a message that landed after the clear — the id is
    // stable per subject, so only the timestamp can tell these apart.
    final cleared = {'dm:1': noon};
    expect(
      isDismissed(cleared, entry('dm:1', noon.add(const Duration(hours: 2)))),
      isFalse,
    );
  });

  test('clearing a row that arrived in the same instant still hides it', () {
    expect(isDismissed({'dm:1': noon}, entry('dm:1', noon)), isTrue);
  });

  test('clearing one row leaves the others alone', () {
    final cleared = {'dm:1': noon.add(const Duration(minutes: 1))};
    expect(isDismissed(cleared, entry('follower:abc', noon)), isFalse);
  });

  test('a local timestamp is compared in UTC, not as written', () {
    final localNoon = noon.toLocal();
    final cleared = {'dm:1': noon.add(const Duration(minutes: 1))};
    expect(isDismissed(cleared, entry('dm:1', localNoon)), isTrue);
  });
}
