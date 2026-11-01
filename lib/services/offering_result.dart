import 'dart:async';

import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

/// Why the paywall has no prices. Every one of these used to surface as the
/// same "Couldn't load pricing" card, so a dashboard/key problem (which Retry
/// can never fix) looked identical to a dropped connection.
enum OfferingFailure {
  /// REVENUECAT_*_KEY missing or the wrong kind — build wasn't given
  /// `--dart-define-from-file=dart_defines.env`, or a test-store key.
  invalidKey,

  /// The SDK never finished `configure` (no signed-in user yet, or init threw).
  notConfigured,

  /// Offline / timed out / backend unreachable. Retry can fix this.
  network,

  /// Play Store / Billing unavailable on this device (emulator without Play,
  /// blocked store, Play Billing too old).
  storeUnavailable,

  /// RevenueCat reached, but the store products it points at couldn't be
  /// fetched: product not Active in Play Console, not attached to the
  /// package, or the installed package id (e.g. `.debug`) isn't the app the
  /// products are published under.
  storeConfig,

  /// Offerings came back but none is marked Current.
  noCurrentOffering,

  /// The current offering has no `$rc_annual` / `$rc_monthly` package.
  packagesMissing,

  unknown,
}

extension OfferingFailureInfo on OfferingFailure {
  /// Retry (or a moment's wait) can plausibly fix it. The rest are config
  /// problems a user can't resolve — those get reported, not just retried.
  bool get isTransient =>
      this == OfferingFailure.network ||
      this == OfferingFailure.notConfigured ||
      this == OfferingFailure.unknown;
}

class OfferingResult {
  final Package? annual;
  final Package? monthly;
  final OfferingFailure? failure;

  /// Developer-facing detail (raw error, offering/package ids). Logged, and
  /// shown on the paywall in debug builds only.
  final String? detail;

  const OfferingResult({this.annual, this.monthly, this.failure, this.detail});

  const OfferingResult.failed(OfferingFailure this.failure, [this.detail])
    : annual = null,
      monthly = null;

  bool get hasPackages => annual != null || monthly != null;
}

/// What a `getOfferings()` response means for the paywall.
OfferingResult resultFromOfferings(Offerings offerings) {
  final current = offerings.current;
  if (current == null) {
    return OfferingResult.failed(
      OfferingFailure.noCurrentOffering,
      'No Current offering. offerings.all keys=${offerings.all.keys.toList()}',
    );
  }
  if (current.annual == null && current.monthly == null) {
    final ids = current.availablePackages.map((p) => p.identifier).join(', ');
    return OfferingResult.failed(
      OfferingFailure.packagesMissing,
      'Offering "${current.identifier}" has no \$rc_annual/\$rc_monthly '
      'package. Packages: [$ids]',
    );
  }
  return OfferingResult(annual: current.annual, monthly: current.monthly);
}

/// Maps whatever `getOfferings()` threw onto an [OfferingFailure].
OfferingFailure classifyOfferingsError(Object error) {
  if (error is TimeoutException) return OfferingFailure.network;
  if (error is! PlatformException) return OfferingFailure.unknown;
  final PurchasesErrorCode code;
  try {
    code = PurchasesErrorHelper.getErrorCode(error);
  } catch (_) {
    return OfferingFailure.unknown;
  }
  switch (code) {
    case PurchasesErrorCode.networkError:
    case PurchasesErrorCode.offlineConnectionError:
    case PurchasesErrorCode.productRequestTimeout:
    case PurchasesErrorCode.apiEndpointBlocked:
    case PurchasesErrorCode.unexpectedBackendResponseError:
    case PurchasesErrorCode.unknownBackendError:
      return OfferingFailure.network;
    case PurchasesErrorCode.storeProblemError:
    case PurchasesErrorCode.purchaseNotAllowedError:
      return OfferingFailure.storeUnavailable;
    case PurchasesErrorCode.configurationError:
    case PurchasesErrorCode.productNotAvailableForPurchaseError:
    case PurchasesErrorCode.invalidCredentialsError:
      return OfferingFailure.storeConfig;
    default:
      return OfferingFailure.unknown;
  }
}

/// Null when [key] looks like a real public SDK key for this platform;
/// otherwise a developer-facing reason. Catches the two ways this has bitten
/// before: a build without dart-defines (empty key) and a RevenueCat Test
/// Store key (`test_…`) in a release build. Debug builds may use a Test
/// Store key — see [selectRevenueCatKey].
String? revenueCatKeyProblem({
  required String key,
  required bool isAndroid,
  bool isDebug = false,
}) {
  if (isDebug && key.startsWith('test_')) return null;
  final name = isAndroid ? 'REVENUECAT_ANDROID_KEY' : 'REVENUECAT_IOS_KEY';
  if (key.isEmpty) {
    return '$name is empty — run/build with '
        '--dart-define-from-file=dart_defines.env';
  }
  final prefix = isAndroid ? 'goog_' : 'appl_';
  if (!key.startsWith(prefix)) {
    return '$name must start with "$prefix" (got a ${key.length}-char key '
        'starting "${key.substring(0, key.length < 5 ? key.length : 5)}")';
  }
  return null;
}

/// Debug builds install as `com.hari.endura.debug` (so `flutter run` never
/// replaces the Play app), and Play has no products for that package id —
/// RevenueCat then fails with "None of the products … could be fetched".
/// So debug builds use the RevenueCat Test Store key when one is provided;
/// release builds always use the real store key.
String selectRevenueCatKey({
  required bool isAndroid,
  required bool isDebug,
  required String androidKey,
  required String iosKey,
  required String testStoreKey,
}) {
  if (isDebug && testStoreKey.isNotEmpty) return testStoreKey;
  return isAndroid ? androidKey : iosKey;
}
