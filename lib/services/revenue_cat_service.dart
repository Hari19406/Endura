import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:purchases_ui_flutter/purchases_ui_flutter.dart';

import 'profile_service.dart';

class RevenueCatService {
  static const _androidKey = String.fromEnvironment('REVENUECAT_ANDROID_KEY');
  static const _iosKey = String.fromEnvironment('REVENUECAT_IOS_KEY');

  /// Ceiling on the three native store calls below. Without it, a stalled
  /// store/network connection leaves the paywall's spinner running forever —
  /// nothing in the Purchases SDK itself times out on its own. Callers still
  /// see a plain `TimeoutException`, so their existing catch blocks (and,
  /// for the two that already degrade gracefully, no catch at all) keep
  /// working — this only bounds how long they can wait.
  static const _networkTimeout = Duration(seconds: 15);

  // Cached pro status — updated by the listener set up in init()
  static final ValueNotifier<bool> isProNotifier = ValueNotifier(false);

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
  static Future<void> init(String supabaseUserId) =>
      _serial(() => _init(supabaseUserId));

  static Future<void> _init(String userId) async {
    switch (initActionFor(
      configured: _configured,
      identifiedUserId: _identifiedUserId,
      userId: userId,
    )) {
      case RcInitAction.configure:
        if (kDebugMode) await Purchases.setLogLevel(LogLevel.debug);
        final apiKey = Platform.isAndroid ? _androidKey : _iosKey;
        if (kDebugMode) {
          debugPrint(
            '[RevenueCat] configure: key length=${apiKey.length}, '
            'startsWith goog_=${apiKey.startsWith('goog_')}, '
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
    // Only a signed-in (identified) user has a profile row to mirror onto.
    if (_identifiedUserId == null) return;
    _hasKnownStatus = true;
    if (syncAlways || changed) _syncProToProfile(nowPro);
  }

  static void _resetStatus() {
    isProNotifier.value = false;
    _hasKnownStatus = false;
  }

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

  /// Returns the annual and monthly packages from the default offering.
  static Future<({Package? annual, Package? monthly})> getOffering() async {
    try {
      final offerings = await Purchases.getOfferings().timeout(_networkTimeout);
      final current = offerings.current;
      if (kDebugMode) {
        debugPrint(
          '[RevenueCat] getOffering: current="${current?.identifier}", '
          'packages=${current?.availablePackages.length}',
        );
        if (current == null || current.availablePackages.isEmpty) {
          debugPrint(
            '[RevenueCat] getOffering: offerings.all keys='
            '${offerings.all.keys.toList()}',
          );
        }
        _logOfferingDiagnostics(current);
      }
      return (annual: current?.annual, monthly: current?.monthly);
    } on TimeoutException catch (e) {
      debugPrint(
        '[RevenueCat] getOffering timed out after '
        '${_networkTimeout.inSeconds}s: $e',
      );
      return (annual: null, monthly: null);
    } catch (e) {
      debugPrint('[RevenueCat] getOffering error: $e');
      return (annual: null, monthly: null);
    }
  }

  /// Debug-only: makes a misconfigured dashboard (vs. a genuine network
  /// failure) distinguishable in logcat. Both look identical to the paywall
  /// UI — "Couldn't load pricing" either way — but a null [current] or a
  /// present offering whose `annual`/`monthly` are still null are dashboard
  /// problems no amount of retrying fixes, not transient ones.
  static void _logOfferingDiagnostics(Offering? current) {
    if (current == null) {
      debugPrint(
        '[RevenueCat] getOffering: no current offering returned. Check the '
        '"default" offering is set as the CURRENT offering in the '
        'RevenueCat dashboard.',
      );
      return;
    }
    final packages = current.availablePackages;
    debugPrint(
      '[RevenueCat] getOffering: offering "${current.identifier}" — '
      '${packages.length} package(s): '
      '${packages.map((p) => p.identifier).join(', ')}',
    );
    if (current.annual == null && current.monthly == null) {
      debugPrint(
        '[RevenueCat] getOffering: neither \$rc_annual nor \$rc_monthly '
        'resolved on this offering. Either the package(s) above are typed '
        'as something other than Annual/Monthly in the RC dashboard, or '
        'they have no Play Store product attached for this app — cross-check '
        'Offerings → "${current.identifier}" → Packages against the '
        'Play Console subscription products.',
      );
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
      return nowPro;
    } on TimeoutException catch (e) {
      debugPrint(
        '[RevenueCat] purchasePackage timed out after '
        '${_networkTimeout.inSeconds}s: $e',
      );
      rethrow;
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
