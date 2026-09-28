import 'dart:async';
import 'dart:convert';
import 'dart:io' if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';

// Product IDs must match exactly what is configured in Google Play Console.
// Format: examsaver_{plan}_{cycle}
const kIapProductIds = <String>{
  'examsaver_standard_weekly',
  'examsaver_standard_monthly',
  'examsaver_standard_yearly',
  'examsaver_premium_weekly',
  'examsaver_premium_monthly',
  'examsaver_premium_yearly',
};

/// The weekly products, which may not exist in Play Console yet.
///
/// Querying for an ID Play doesn't know is harmless — it comes back in
/// `notFoundIDs` and never throws — so these can be listed before the base
/// plans are created. The paywall checks [IapService.products] for them rather
/// than checking the platform, which means the Weekly tab switches itself on
/// the day the base plans go live, with no app release.
const kIapWeeklyProductIds = <String>{
  'examsaver_standard_weekly',
  'examsaver_premium_weekly',
};

enum PurchaseResultStatus { pending, success, error, canceled }

class PurchaseResult {
  final PurchaseResultStatus status;
  final String? error;

  const PurchaseResult._(this.status, {this.error});

  factory PurchaseResult.pending() =>
      const PurchaseResult._(PurchaseResultStatus.pending);
  factory PurchaseResult.success() =>
      const PurchaseResult._(PurchaseResultStatus.success);
  factory PurchaseResult.error(String msg) =>
      PurchaseResult._(PurchaseResultStatus.error, error: msg);
  factory PurchaseResult.canceled() =>
      const PurchaseResult._(PurchaseResultStatus.canceled);
}

class IapService {
  final _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;

  final _resultController = StreamController<PurchaseResult>.broadcast();

  /// Listen to this stream to receive purchase outcomes.
  Stream<PurchaseResult> get resultStream => _resultController.stream;

  Map<String, ProductDetails> _products = {};

  /// Returns loaded Play Store product details, keyed by product ID.
  Map<String, ProductDetails> get products => _products;

  bool _available = false;
  bool get isAvailable => _available;

  Future<void> init() async {
    if (!Platform.isAndroid) return;

    _available = await _iap.isAvailable();
    if (!_available) return;

    _purchaseSubscription = _iap.purchaseStream.listen(
      _handlePurchaseUpdates,
      onDone: dispose,
    );

    await _queryProducts();
  }

  Future<void> _queryProducts() async {
    final response = await _iap.queryProductDetails(kIapProductIds);
    _products = {for (final p in response.productDetails) p.id: p};
  }

  /// Re-fetches products from Play Store — call this when opening the paywall.
  Future<Map<String, ProductDetails>> refreshProducts() async {
    await _queryProducts();
    return _products;
  }

  /// Initiates a Play Billing subscription purchase.
  ///
  /// [plan] is 'standard' or 'premium'.
  /// [cycle] is 'monthly' or 'yearly'.
  Future<void> subscribe({
    required String plan,
    required String cycle,
  }) async {
    final productId = 'examsaver_${plan}_$cycle';
    final product = _products[productId];
    if (product == null) {
      _resultController.add(PurchaseResult.error('Product $productId not found in Play Store'));
      return;
    }
    final param = PurchaseParam(productDetails: product);
    await _iap.buyNonConsumable(purchaseParam: param);
  }

  /// Restores previously purchased subscriptions (required by Play Store policy).
  Future<void> restorePurchases() async {
    await _iap.restorePurchases();
  }

  void _handlePurchaseUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      switch (purchase.status) {
        case PurchaseStatus.pending:
          _resultController.add(PurchaseResult.pending());

        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          final ok = await _verifyWithBackend(purchase);
          if (ok) {
            await _iap.completePurchase(purchase);
            _resultController.add(PurchaseResult.success());
          } else {
            _resultController
                .add(PurchaseResult.error('Purchase verification failed'));
          }

        case PurchaseStatus.error:
          _resultController.add(
            PurchaseResult.error(
                purchase.error?.message ?? 'Purchase failed'),
          );

        case PurchaseStatus.canceled:
          _resultController.add(PurchaseResult.canceled());
      }
    }
  }

  Future<bool> _verifyWithBackend(PurchaseDetails purchase) async {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) return false;

    try {
      final res = await BackendAuth.send(
        (token) => http.post(
          Uri.parse(
              '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/billing/verify-play'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'purchase_token':
                purchase.verificationData.serverVerificationData,
            'product_id': purchase.productID,
            // Update this to your production package name before publishing.
            'package_name': 'com.examsaverapp.app',
          }),
        ),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    _purchaseSubscription?.cancel();
    _resultController.close();
  }
}
