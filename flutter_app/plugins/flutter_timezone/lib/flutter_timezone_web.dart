import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';

class FlutterTimezonePlugin {
  static void registerWith(Registrar registrar) {
    final MethodChannel channel = MethodChannel(
      'flutter_timezone',
      const StandardMethodCodec(),
      registrar,
    );
    final FlutterTimezonePlugin instance = FlutterTimezonePlugin();
    channel.setMethodCallHandler(instance.handleMethodCall);
  }

  Future<dynamic> handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'getLocalTimezone':
        return _getLocalTimeZone();
      case 'getAvailableTimezones':
        return [_getLocalTimeZone()];
      default:
        throw PlatformException(
          code: 'Unimplemented',
          details:
              "The flutter_timezone plugin for web doesn't implement the method '${call.method}'",
        );
    }
  }

  String _getLocalTimeZone() {
    return jsDateTimeFormat().resolvedOptions().timeZone.toDart;
  }
}

@JS('Intl.DateTimeFormat')
external JSDateTimeFormat jsDateTimeFormat();

extension type JSDateTimeFormat._(JSObject _) implements JSObject {
  external JSResolvedOptions resolvedOptions();
}

extension type JSResolvedOptions._(JSObject _) implements JSObject {
  external JSString get timeZone;
}
