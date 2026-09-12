import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/core/services/app_update_service.dart';

Map<String, dynamic> row({
  String status = 'ok',
  int? latestBuild,
  String? latestVersion,
  String? message,
  String? storeUrl,
}) =>
    {
      'status': status,
      'latest_build': latestBuild,
      'latest_version': latestVersion,
      'update_message': message,
      'store_url': storeUrl,
    };

void main() {
  group('parseUpdateVerdict', () {
    test('reads the three statuses the server can send', () {
      expect(parseUpdateVerdict('ok'), AppUpdateVerdict.ok);
      expect(parseUpdateVerdict('optional'), AppUpdateVerdict.optional);
      expect(parseUpdateVerdict('required'), AppUpdateVerdict.forced);
    });

    // The contract that stops a future migration bricking a shipped build.
    test('fails open on anything it does not recognise', () {
      expect(parseUpdateVerdict(null), AppUpdateVerdict.ok);
      expect(parseUpdateVerdict('sunset'), AppUpdateVerdict.ok);
      expect(parseUpdateVerdict(''), AppUpdateVerdict.ok);
      expect(parseUpdateVerdict(42), AppUpdateVerdict.ok);
      expect(parseUpdateVerdict(<String, dynamic>{}), AppUpdateVerdict.ok);
    });
  });

  group('AppUpdateStatus.fromRow', () {
    test('unwraps the single-element list PostgREST returns', () {
      final status = AppUpdateStatus.fromRow([
        row(status: 'optional', latestBuild: 11, latestVersion: '1.4.0'),
      ]);

      expect(status.verdict, AppUpdateVerdict.optional);
      expect(status.latestBuild, 11);
      expect(status.latestVersion, '1.4.0');
    });

    test('accepts a bare map as well as a list', () {
      expect(
        AppUpdateStatus.fromRow(row(status: 'required')).verdict,
        AppUpdateVerdict.forced,
      );
    });

    test('carries the message and store override through', () {
      final status = AppUpdateStatus.fromRow([
        row(
          status: 'required',
          message: 'This version can no longer sync your materials.',
          storeUrl: 'https://example.test/listing',
        ),
      ]);

      expect(status.message, 'This version can no longer sync your materials.');
      expect(status.storeUrl, 'https://example.test/listing');
    });

    test('never blocks on a malformed or empty response', () {
      for (final malformed in <Object?>[null, <Object?>[], 'nope', 7]) {
        expect(
          AppUpdateStatus.fromRow(malformed).verdict,
          AppUpdateVerdict.ok,
          reason: 'a $malformed response must not gate the app',
        );
      }
    });

    test('tolerates latest_build arriving as a string', () {
      final status = AppUpdateStatus.fromRow([
        {'status': 'optional', 'latest_build': '11'},
      ]);

      expect(status.latestBuild, 11);
    });

    test('leaves latest_build null when it is missing', () {
      expect(AppUpdateStatus.fromRow([row()]).latestBuild, isNull);
    });
  });
}
