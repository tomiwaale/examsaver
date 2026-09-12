import 'package:flutter/material.dart';

/// A message written to the `notifications` table — today only admin messages,
/// which have no other home in the app. Everything else in the bell is derived
/// from the table that already owns it (challenges, follows, shares, DMs).
class AppNotification {
  final String id;
  final String kind;
  final String title;
  final String body;

  /// In-app destination for a tap, or null when the row is informational.
  final String? route;
  final String? imageUrl;
  final DateTime? readAt;
  final DateTime createdAt;

  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.route,
    this.imageUrl,
    this.readAt,
    required this.createdAt,
  });

  bool get isRead => readAt != null;

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        id: j['id'] as String,
        kind: (j['kind'] as String?) ?? 'admin',
        title: j['title'] as String,
        body: j['body'] as String,
        route: j['route'] as String?,
        imageUrl: j['image_url'] as String?,
        readAt: j['read_at'] != null
            ? DateTime.parse(j['read_at'] as String)
            : null,
        createdAt: DateTime.parse(j['created_at'] as String),
      );
}

/// What the bell lists: one row, whatever it was built from.
///
/// The feed merges six sources that share no schema, so they are flattened to
/// this before sorting. Actions stay on the destination screens — a row's job
/// is to say what happened and get you there, not to re-implement accept and
/// decline in a list.
class NotificationEntry {
  final String id;
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final DateTime timestamp;

  /// Where a tap goes. Null rows are informational and just mark themselves read.
  final String? route;

  /// Drives the unread dot and the badge count.
  final bool unread;

  /// Set for rows that carry their own avatar (people-shaped notifications).
  final String? avatarUrl;
  final String? avatarName;

  const NotificationEntry({
    required this.id,
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.timestamp,
    required this.route,
    required this.unread,
    this.avatarUrl,
    this.avatarName,
  });
}
