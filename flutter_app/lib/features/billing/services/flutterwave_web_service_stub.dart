// Stub for non-web platforms. The paywall routes to Play Billing (Android)
// or Flutterwave redirect (iOS) instead — this is never called at runtime.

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
          status: FwResult.success, txRef: txRef, transactionId: transactionId);
  factory FwCheckoutResult.canceled() =>
      const FwCheckoutResult._(status: FwResult.canceled);
  factory FwCheckoutResult.error(String msg) =>
      FwCheckoutResult._(status: FwResult.error, error: msg);
}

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
}) async =>
    FwCheckoutResult.error('Not available on this platform');

Future<bool> verifyFlutterwavePayment(String txRef, String txId) async => false;
