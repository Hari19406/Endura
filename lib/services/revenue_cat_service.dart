import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:purchases_ui_flutter/purchases_ui_flutter.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'analytics_service.dart';
import 'offering_result.dart';
import 'profile_service.dart';

class RevenueCatService {
  static const _androidKey = String.fromEnvironment('REVENUECAT_ANDROID_KEY');
  static const _iosKey = String.fromEnvironment('REVENUECAT_IOS_KEY');

  /// Optional, debug builds only — see [selectRevenueCatKey].
  static const _testStoreKey = String.fromEnvironment(
    'REVENUECAT_TEST_STORE_KEY',
  );

  static String get _apiKey => selectRevenueCatKey(
    isAndroid: Platform.isAndroid,
    isDebug: kDebugMode,
    androidKey: _androidKey,
    iosKey: _iosKey,
    testStoreKey: _testStoreKey,
  );

  static String? get _keyProblem => revenueCatKeyProblem(
    key: _apiKey,
    isAndroid: Platform.isAndroid,
    isDebug: kDebugMode,
  );

  /// Ceiling on the three native store calls below. Without it, a stalled
  /// store/network connection leaves the paywall's spinner running forever —
  /// nothing in the Purchases SDK itself times out on its own. Callers still
  /// see a plain `TimeoutException`, so their existing catch blocks (and,
  /// for the two that already degrade gracefully, no catch at all) keep
  /// working — this only bounds how long they can wait.
  static const _networkTimeout = Duration(seconds: 15);

  // Cached pro status — updated by the listener set up in init()
  static final ValueNotifier<bool> isProNotifier = ValueNotifier(false);

  /// Where the Pro in [isProNotifier] comes from, for the Settings card. Null
  /// when not Pro. Gating must keep using [isProNotifier].
  static final ValueNotifier<ProDetails?> proDetailsNotifier = ValueNotifier(
    null,
  );

  /// True once a real CustomerInfo has been seen for the signed-in user. Until
  /// then [isProNotifier] is only a default `false`, so nothing should persist
  /// it (e.g. onto `profiles.is_pro`) — that would strip a payer's badge
  /// whenever the store was unreachable at startup.
  static bool get hasKnownStatus => _hasKnownStatus;
  static bool _hasKnownStatus = false;

  /// SDK configured (once per process — RevenueCat must not be configured
  /// twice) and which app user it is identified as (null = anonymous, i.e.
  /// after [logOut]).
  static bool _configured = false;
  static String? _identifiedUserId;

  /// Serialises [init] / [logOut]: startup and the auth listener both call
  /// [init] on launch, and an account switch must not interleave with them.
  static Future<void> _queue = Future.value();

  /// Mirror the entitlement onto `profiles.is_pro` so it can drive the verified
  /// badge on the activity feed. Best-effort — never throws.
  static void _syncProToProfile(bool isPro) {
    ProfileService.instance
        .updateField('is_pro', isPro)
        .catchError((_) => false);
  }

  static Future<void> _serial(Future<void> Function() task) {
    final next = _queue.catchError((_) {}).then((_) => task());
    _queue = next.catchError((_) {});
    return next;
  }

  /// Identifies [supabaseUserId] with RevenueCat and refreshes [isProNotifier].
  /// Safe to call repeatedly: the first call configures the SDK, the same user
  /// again only refreshes, and a different user switches via `logIn` — never
  /// a second `configure`, which would also stack duplicate listeners.
  static Future<void> init(String supabaseUserId) => _serial(() async {
    try {
      await _init(supabaseUserId);
      _lastInitError = null;
    } catch (e) {
      // Remembered so the paywall can say *why* it has no prices.
      _lastInitError = '$e';
      rethrow;
    }
  });

  /// Last reason [init] failed (null once it succeeds).
  static String? _lastInitError;

  static Future<void> _init(String userId) async {
    switch (initActionFor(
      configured: _configured,
      identifiedUserId: _identifiedUserId,
      userId: userId,
    )) {
      case RcInitAction.configure:
        final apiKey = _apiKey;
        final keyProblem = _keyProblem;
        if (keyProblem != null) throw StateError(keyProblem);
        if (kDebugMode) await Purchases.setLogLevel(LogLevel.debug);
        if (kDebugMode) {
          debugPrint(
            '[RevenueCat] configure: key length=${apiKey.length}, '
            'store=${apiKey.split('_').first}, '
            'appUserID=$userId',
          );
        }
        final config = PurchasesConfiguration(apiKey)..appUserID = userId;
        await Purchases.configure(config);
        _configured = true;
        _identifiedUserId = userId;
        // Debug-only: drop any cached CustomerInfo so testing starts from a
        // fresh network fetch rather than a stale local copy.
        if (kDebugMode) await Purchases.invalidateCustomerInfoCache();
        // Keep cache live — fires when subscription status changes. Added
        // exactly once; it follows whichever user the SDK is identified as.
        Purchases.addCustomerInfoUpdateListener(
          (info) => _apply(info, syncAlways: false),
        );
        await _refresh();
      case RcInitAction.switchUser:
        // Never show the previous account's Pro for this one — not briefly,
        // and not if the switch fails (fail closed).
        _resetStatus();
        try {
          final result = await Purchases.logIn(userId).timeout(_networkTimeout);
          _identifiedUserId = userId;
          _apply(result.customerInfo, syncAlways: true);
        } catch (e) {
          debugPrint('[RevenueCat] WARNING: logIn failed: $e');
        }
      case RcInitAction.refresh:
        await _refresh();
    }
  }

  /// Seeds / refreshes the cache. A billing/network failure here must not
  /// block app startup; the listener still updates it once the SDK recovers.
  static Future<void> _refresh() async {
    try {
      final info = await Purchases.getCustomerInfo().timeout(_networkTimeout);
      _apply(info, syncAlways: true);
    } catch (e) {
      debugPrint('[RevenueCat] WARNING: getCustomerInfo failed: $e');
    }
  }

  static void _apply(CustomerInfo info, {required bool syncAlways}) {
    final nowPro = info.entitlements.active.containsKey('endura_pro');
    final changed = isProNotifier.value != nowPro || !_hasKnownStatus;
    isProNotifier.value = nowPro;
    _applyDetails(info);
    // Only a signed-in (identified) user has a profile row to mirror onto.
    if (_identifiedUserId == null) return;
    _hasKnownStatus = true;
    if (syncAlways || changed) _syncProToProfile(nowPro);
  }

  static void _applyDetails(CustomerInfo info) {
    final entitlement = info.entitlements.active['endura_pro'];
    proDetailsNotifier.value = proDetailsFrom(
      isPro: entitlement != null,
      activeSubscriptions: info.activeSubscriptions,
      expirationDate: entitlement?.expirationDate,
    );
  }

  static void _resetStatus() {
    isProNotifier.value = false;
    proDetailsNotifier.value = null;
    _hasKnownStatus = false;
  }

  /// Fetches entitlements fresh from RevenueCat. The SDK caches CustomerInfo
  /// and only hears about server-side grants when asked, so a referral reward
  /// wouldn't appear without this. Never throws.
  static Future<void> refreshEntitlements() => _serial(() async {
    if (!_configured || _identifiedUserId == null) return;
    try {
      await Purchases.invalidateCustomerInfoCache().timeout(_networkTimeout);
    } catch (e) {
      debugPrint('[RevenueCat] WARNING: cache invalidation failed: $e');
    }
    await _refresh();
  });

  /// Sign-out: drop Pro immediately and detach this device's RevenueCat
  /// identity, so the next account to sign in here never inherits it.
  static Future<void> logOut() => _serial(() async {
    _resetStatus();
    if (!_configured || _identifiedUserId == null) return;
    _identifiedUserId = null;
    try {
      // logOut throws for an already-anonymous user.
      if (!await Purchases.isAnonymous) {
        await Purchases.logOut().timeout(_networkTimeout);
      }
    } catch (e) {
      debugPrint('[RevenueCat] WARNING: logOut failed: $e');
    }
  });

  /// Loads the annual/monthly packages for the paywall, or says *why* it
  /// can't ([OfferingResult.failure]) — never just "null".
  ///
  /// Self-healing: if startup never configured the SDK (init threw, or the
  /// paywall opened before sign-in finished) it configures now instead of
  /// leaving every Retry to fail the same way, and transient failures get one
  /// automatic second attempt. Non-transient ones (bad key, dashboard/Play
  /// config) are reported to analytics + Crashlytics so a broken release is
  /// noticed without a user having to complain.
  static Future<OfferingResult> fetchOffering() async {
    var result = await _attemptOffering();
    if (result.failure?.isTransient ?? false) {
      await Future<void>.delayed(const Duration(seconds: 1));
      result = await _attemptOffering();
    }
    final failure = result.failure;
    if (failure != null) {
      debugPrint(
        '[RevenueCat] fetchOffering FAILED: ${failure.name} — ${result.detail}',
      );
      _reportOfferingFailure(failure, result.detail);
    } else if (kDebugMode) {
      debugPrint(
        '[RevenueCat] fetchOffering ok: annual=${result.annual?.identifier}, '
        'monthly=${result.monthly?.identifier}',
      );
    }
    return result;
  }

  static Future<OfferingResult> _attemptOffering() async {
    final keyProblem = _keyProblem;
    if (keyProblem != null) {
      return OfferingResult.failed(OfferingFailure.invalidKey, keyProblem);
    }
    if (!_configured) {
      final user = Supabase.instance.client.auth.currentUser;
      if (user != null) {
        try {
          await init(user.id);
        } catch (_) {
          // _lastInitError carries the reason.
        }
      }
      if (!_configured) {
        return OfferingResult.failed(
          OfferingFailure.notConfigured,
          _lastInitError ??
              (user == null
                  ? 'No signed-in user, so RevenueCat was never configured'
                  : 'RevenueCat configure did not complete'),
        );
      }
    }
    try {
      final offerings = await Purchases.getOfferings().timeout(_networkTimeout);
      return resultFromOfferings(offerings);
    } catch (e) {
      final failure = classifyOfferingsError(e);
      if (kDebugMode &&
          failure == OfferingFailure.storeConfig &&
          !_apiKey.startsWith('test_')) {
        return OfferingResult.failed(
          failure,
          'Expected on a debug build: it installs as com.hari.endura.debug, '
          'which Play has no products for. Add REVENUECAT_TEST_STORE_KEY to '
          'dart_defines.env, or check pricing on an internal-testing build. '
          'Raw: $e',
        );
      }
      return OfferingResult.failed(failure, '$e');
    }
  }

  static String? _reportedFailure;

  /// Once per failure kind per process — Retry taps shouldn't spam.
  static void _reportOfferingFailure(OfferingFailure failure, String? detail) {
    // Debug builds can't load Play products by design — don't let them
    // pollute the funnel or bury a real release failure.
    if (kDebugMode) return;
    if (_reportedFailure == failure.name) return;
    _reportedFailure = failure.name;
    Analytics.capture(
      'paywall_pricing_failed',
      properties: {'reason': failure.name},
    ).catchError((_) {});
    if (failure.isTransient) return;
    try {
      FirebaseCrashlytics.instance
          .recordError(
            Exception('RevenueCat offering unavailable: ${failure.name}'),
            null,
            reason: detail ?? failure.name,
            fatal: false,
          )
          .catchError((_) {});
    } catch (_) {
      // Crashlytics not initialised (tests / dev launcher).
    }
  }

  /// Purchase a specific package. Returns true if the user is now pro.
  ///
  /// A `TimeoutException` (and everything else) is logged and rethrown —
  /// this is a bare service call with no UI state of its own, so the caller
  /// (the paywall screen's busy flag + error snackbar) owns recovering from
  /// it. Left uncaught otherwise, `.timeout()` would just leave the purchase
  /// button's spinner running forever.
  static Future<bool> purchasePackage(Package package) async {
    try {
      final result = await Purchases.purchase(
        PurchaseParams.package(package),
      ).timeout(_networkTimeout);
      final nowPro = result.customerInfo.entitlements.active.containsKey(
        'endura_pro',
      );
      isProNotifier.value = nowPro;
      _applyDetails(result.customerInfo);
      return nowPro;
    } on TimeoutException catch (e) {
      debugPrint(
        '[RevenueCat] purchasePackage timed out after '
        '${_networkTimeout.inSeconds}s: $e',
      );
      rethrow;
    }
  }

  /// The store page where this subscription is managed (App Store or Google
  /// Play), as RevenueCat reports it. Null offline / not subscribed.
  static Future<String?> managementUrl() async {
    try {
      final info = await Purchases.getCustomerInfo().timeout(_networkTimeout);
      return info.managementURL;
    } catch (e) {
      debugPrint('[RevenueCat] managementUrl failed: $e');
      return null;
    }
  }

  static Future<void> presentCustomerCenter() async {
    await RevenueCatUI.presentCustomerCenter();
  }

  /// Same timeout + log-and-rethrow shape as [purchasePackage] — the paywall's
  /// "Restore purchases" button is the caller and owns resetting its own busy
  /// state / showing a message.
  static Future<bool> restorePurchases() async {
    try {
      final info = await Purchases.restorePurchases().timeout(_networkTimeout);
      final nowPro = info.entitlements.active.containsKey('endura_pro');
      isProNotifier.value = nowPro;
      _applyDetails(info);
      return nowPro;
    } on TimeoutException catch (e) {
      debugPrint(
        '[RevenueCat] restorePurchases timed out after '
        '${_networkTimeout.inSeconds}s: $e',
      );
      rethrow;
    }
  }
}

/// Where an active Pro entitlement comes from.
class ProDetails {
  /// Only free promo time (a referral reward): no store subscription to
  /// manage, and subscribing is still possible.
  final bool isPromoOnly;

  /// When the entitlement ends, if RevenueCat reports a date.
  final DateTime? expiresAt;

  const ProDetails({required this.isPromoOnly, this.expiresAt});
}

/// RevenueCat names promotional grants with an `rc_promo` prefix, so any other
/// active subscription means the user is really paying through a store.
@visibleForTesting
ProDetails? proDetailsFrom({
  required bool isPro,
  required List<String> activeSubscriptions,
  required String? expirationDate,
}) {
  if (!isPro) return null;
  return ProDetails(
    isPromoOnly: !activeSubscriptions.any((id) => !id.startsWith('rc_promo')),
    expiresAt: expirationDate == null
        ? null
        : DateTime.tryParse(expirationDate)?.toLocal(),
  );
}

/// What [RevenueCatService.init] must do for a sign-in.
enum RcInitAction { configure, refresh, switchUser }

@visibleForTesting
RcInitAction initActionFor({
  required bool configured,
  required String? identifiedUserId,
  required String userId,
}) {
  if (!configured) return RcInitAction.configure;
  return identifiedUserId == userId
      ? RcInitAction.refresh
      : RcInitAction.switchUser;
}
