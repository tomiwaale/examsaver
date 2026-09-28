import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:examsaver/core/services/backend_auth.dart';

/// A token source that hands out [current] and, on a forced refresh, whatever
/// [refreshed] says — the refresh endpoint's answer, or null when signed out.
class _Tokens {
  _Tokens(this.current, {this.refreshed});

  String? current;
  final String? refreshed;
  int forcedRefreshes = 0;

  Future<String?> call({bool forceRefresh = false}) async {
    if (forceRefresh) {
      forcedRefreshes++;
      current = refreshed;
    }
    return current;
  }
}

void main() {
  group('BackendAuth.sendWith', () {
    test('a request that is not refused goes out once, untouched', () async {
      final tokens = _Tokens('good');
      final sent = <String>[];

      final res = await BackendAuth.sendWith((token) async {
        sent.add(token);
        return http.Response('ok', 200);
      }, tokens: tokens.call);

      expect(res.statusCode, 200);
      expect(sent, ['good']);
      expect(tokens.forcedRefreshes, 0);
    });

    test('a 401 refreshes once and resends with the new token', () async {
      final tokens = _Tokens('expired', refreshed: 'fresh');
      final sent = <String>[];

      final res = await BackendAuth.sendWith((token) async {
        sent.add(token);
        return token == 'fresh'
            ? http.Response('uploaded', 200)
            : http.Response('{"detail":"Invalid token"}', 401);
      }, tokens: tokens.call);

      expect(res.statusCode, 200);
      expect(res.body, 'uploaded');
      expect(sent, ['expired', 'fresh']);
      expect(tokens.forcedRefreshes, 1);
    });

    test('a refresh that changes nothing does not earn a second 401', () async {
      // Offline: the refresh fails and hands back the token we already sent.
      final tokens = _Tokens('expired', refreshed: 'expired');
      var sends = 0;

      final res = await BackendAuth.sendWith((token) async {
        sends++;
        return http.Response('{"detail":"Token has expired"}', 401);
      }, tokens: tokens.call);

      expect(res.statusCode, 401);
      expect(res.body, contains('expired'), reason: 'the caller still gets the body');
      expect(sends, 1);
    });

    test('signed out during the call: the 401 goes back as it came', () async {
      final tokens = _Tokens('expired', refreshed: null);
      var sends = 0;

      final res = await BackendAuth.sendWith((token) async {
        sends++;
        return http.Response('', 401);
      }, tokens: tokens.call);

      expect(res.statusCode, 401);
      expect(sends, 1);
    });

    test('a streamed 401 is drained and the upload rebuilt', () async {
      final tokens = _Tokens('expired', refreshed: 'fresh');
      final built = <String>[];

      final res = await BackendAuth.sendWith((token) async {
        built.add(token);
        final status = token == 'fresh' ? 200 : 401;
        final body = token == 'fresh' ? '{"material_id":"m1"}' : '{"detail":"Invalid token"}';
        return http.StreamedResponse(Stream.value(body.codeUnits), status);
      }, tokens: tokens.call);

      expect(res.statusCode, 200);
      expect(await res.stream.bytesToString(), '{"material_id":"m1"}');
      expect(built, ['expired', 'fresh'], reason: 'a sent request cannot be re-sent');
    });
  });
}
