import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';

@JS('FlutterwaveCheckout')
external void _flutterwaveCheckout(JSObject config);

enum FwResult { success, canceled, error }

class FwCheckoutResult {
  final FwResult status;
  final String? transactionId;
  final String? txRef;
  final String? error;

  const FwCheckoutResult._({
    required this.status,
    this.transactionId,
    this.txRef,
    this.error,
  });

  factory FwCheckoutResult.success(String txRef, String transactionId) =>
      FwCheckoutResult._(
          status: FwResult.success,
          txRef: txRef,
          transactionId: transactionId);
  factory FwCheckoutResult.canceled() =>
      const FwCheckoutResult._(status: FwResult.canceled);
  factory FwCheckoutResult.error(String msg) =>
      FwCheckoutResult._(status: FwResult.error, error: msg);
}

JSObject _makeObj(Map<String, JSAny?> props) {
  final obj = JSObject();
  for (final e in props.entries) {
    obj.setProperty(e.key.toJS, e.value);
  }
  return obj;
}

String _strProp(JSObject obj, String key) =>
    (obj.getProperty(key.toJS) as JSString?)?.toDart ?? '';

Future<FwCheckoutResult> openFlutterwaveInline({
  required String txRef,
  required double amount,
  required String currency,
  required String plan,
  required String billingCycle,
  required String userId,
  required String userEmail,
  required String userName,
  int? paymentPlanId,
  String? publicKey,
}) {
  final completer = Completer<FwCheckoutResult>();
  final description =
      '${plan[0].toUpperCase()}${plan.substring(1)} Plan — '
      '${billingCycle[0].toUpperCase()}${billingCycle.substring(1)}';

  // JSAny? return type satisfies Function1Extensions<T extends JSAny?> constraint.
  JSAny? onPayment(JSAny? data) {
    if (completer.isCompleted || data == null) return null;
    final obj = data as JSObject;
    final status = _strProp(obj, 'status');
    if (status == 'successful') {
      final idProp = obj.getProperty('transaction_id'.toJS);
      final txId = idProp is JSNumber
          ? idProp.toDartInt.toString()
          : _strProp(obj, 'transaction_id');
      final rawRef = _strProp(obj, 'tx_ref');
      completer.complete(
          FwCheckoutResult.success(rawRef.isNotEmpty ? rawRef : txRef, txId));
    } else if (status == 'cancelled') {
      completer.complete(FwCheckoutResult.canceled());
    } else {
      completer.complete(FwCheckoutResult.error('Payment status: $status'));
    }
    return null;
  }

  JSAny? onClose() {
    if (!completer.isCompleted) {
      completer.complete(FwCheckoutResult.canceled());
    }
    return null;
  }

  // Prefer the key the backend serves (guaranteed to match the account whose
  // secret key is charging), falling back to the compile-time constant.
  final resolvedPublicKey = (publicKey != null && publicKey.isNotEmpty)
      ? publicKey
      : AppConstants.flutterwavePublicKey;

  final config = <String, JSAny?>{
    'public_key': resolvedPublicKey.toJS,
    'tx_ref': txRef.toJS,
    'amount': amount.toJS,
    'currency': currency.toJS,
    'payment_options': 'card'.toJS,
    'meta': _makeObj({
      'user_id': userId.toJS,
      'plan': plan.toJS,
      'billing_cycle': billingCycle.toJS,
    }),
    'customer': _makeObj({
      'email': userEmail.toJS,
      'name': userName.toJS,
    }),
    'customizations': _makeObj({
      'title': AppConstants.appName.toJS,
      'description': description.toJS,
    }),
    'callback': onPayment.toJS,
    'onclose': onClose.toJS,
  };

  // Attaching the payment plan ID makes Flutterwave auto-charge the card on
  // every renewal cycle and send charge.completed webhooks for each renewal.
  if (paymentPlanId != null) {
    config['payment_plan'] = paymentPlanId.toJS;
  }

  _flutterwaveCheckout(_makeObj(config));

  return completer.future;
}

Future<bool> verifyFlutterwavePayment(String txRef, String txId) async {
  final session = Supabase.instance.client.auth.currentSession;
  if (session == null) return false;

  try {
    final res = await BackendAuth.send(
      (token) => http.post(
        Uri.parse(
            '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/verify'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'tx_ref': txRef, 'tx_id': txId}),
      ),
    );
    return res.statusCode == 200;
  } catch (_) {
    return false;
  }
}
