import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../services/iap_service.dart';

/// Singleton service — lives for the app's lifetime.
final iapServiceProvider = Provider<IapService>((ref) {
  final service = IapService();
  ref.onDispose(service.dispose);
  return service;
});

/// Initialises the IAP service and loads products from Play Store.
/// Watch this before showing the paywall on Android.
final iapInitProvider = FutureProvider<void>((ref) async {
  final service = ref.watch(iapServiceProvider);
  await service.init();
});

/// Resolved product details from Play Store, keyed by product ID.
final iapProductsProvider =
    FutureProvider<Map<String, ProductDetails>>((ref) async {
  final service = ref.watch(iapServiceProvider);
  await ref.watch(iapInitProvider.future);
  return service.refreshProducts();
});
