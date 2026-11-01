/// Regression guard for "Couldn't load pricing": every way the offering can
/// fail must map to a distinct, correctly-handled [OfferingFailure], and the
/// key sanity check must reject the misconfigurations that caused it before.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:run_app/services/offering_result.dart';

const _ctx = PresentedOfferingContext('default', null, null);

Package _pkg(String id, PackageType type) =>
    Package(id, type, StoreProduct('sku_$id', 'd', 't', 1, '₹1', 'INR'), _ctx);

Offering _offering({Package? annual, Package? monthly, List<Package>? all}) =>
    Offering(
      'default',
      'desc',
      const {},
      all ?? [?annual, ?monthly],
      annual: annual,
      monthly: monthly,
    );

PlatformException _rcError(PurchasesErrorCode code) =>
    PlatformException(code: '${code.index}', message: 'x');

void main() {
  group('resultFromOfferings', () {
    test('both packages resolve → success, no failure', () {
      final r = resultFromOfferings(
        Offerings(
          {
            'default': _offering(
              annual: _pkg(r'$rc_annual', PackageType.annual),
              monthly: _pkg(r'$rc_monthly', PackageType.monthly),
            ),
          },
          current: _offering(
            annual: _pkg(r'$rc_annual', PackageType.annual),
            monthly: _pkg(r'$rc_monthly', PackageType.monthly),
          ),
        ),
      );
      expect(r.failure, isNull);
      expect(r.hasPackages, isTrue);
    });

    test(
      'no Current offering → noCurrentOffering (dashboard, not network)',
      () {
        final r = resultFromOfferings(const Offerings({}));
        expect(r.failure, OfferingFailure.noCurrentOffering);
        expect(r.failure!.isTransient, isFalse);
      },
    );

    test('offering without Annual/Monthly packages → packagesMissing', () {
      final r = resultFromOfferings(
        Offerings(
          {},
          current: _offering(all: [_pkg('custom', PackageType.custom)]),
        ),
      );
      expect(r.failure, OfferingFailure.packagesMissing);
      expect(r.detail, contains('custom'));
    });

    test('only monthly present still counts as loaded', () {
      final r = resultFromOfferings(
        Offerings(
          {},
          current: _offering(
            monthly: _pkg(r'$rc_monthly', PackageType.monthly),
          ),
        ),
      );
      expect(r.failure, isNull);
      expect(r.monthly, isNotNull);
    });
  });

  group('classifyOfferingsError', () {
    test('timeout is a network failure (retryable)', () {
      final f = classifyOfferingsError(TimeoutException('x'));
      expect(f, OfferingFailure.network);
      expect(f.isTransient, isTrue);
    });

    test('RevenueCat network / offline codes → network', () {
      expect(
        classifyOfferingsError(_rcError(PurchasesErrorCode.networkError)),
        OfferingFailure.network,
      );
      expect(
        classifyOfferingsError(
          _rcError(PurchasesErrorCode.offlineConnectionError),
        ),
        OfferingFailure.network,
      );
    });

    test('store problems → storeUnavailable, not "check your connection"', () {
      expect(
        classifyOfferingsError(_rcError(PurchasesErrorCode.storeProblemError)),
        OfferingFailure.storeUnavailable,
      );
      expect(
        classifyOfferingsError(
          _rcError(PurchasesErrorCode.purchaseNotAllowedError),
        ),
        OfferingFailure.storeUnavailable,
      );
    });

    test(
      'configurationError (products not fetchable) → storeConfig, non-transient',
      () {
        final f = classifyOfferingsError(
          _rcError(PurchasesErrorCode.configurationError),
        );
        expect(f, OfferingFailure.storeConfig);
        expect(f.isTransient, isFalse);
      },
    );

    test('anything else → unknown', () {
      expect(
        classifyOfferingsError(StateError('boom')),
        OfferingFailure.unknown,
      );
    });
  });

  group('selectRevenueCatKey', () {
    String pick({required bool isDebug, String testStoreKey = ''}) =>
        selectRevenueCatKey(
          isAndroid: true,
          isDebug: isDebug,
          androidKey: 'goog_real',
          iosKey: 'appl_real',
          testStoreKey: testStoreKey,
        );

    test('debug build with a Test Store key uses it (.debug has no Play '
        'products)', () {
      expect(pick(isDebug: true, testStoreKey: 'test_x'), 'test_x');
    });

    test('debug build without one falls back to the Play key', () {
      expect(pick(isDebug: true), 'goog_real');
    });

    test('release build NEVER uses the Test Store key', () {
      expect(pick(isDebug: false, testStoreKey: 'test_x'), 'goog_real');
    });
  });

  group('revenueCatKeyProblem', () {
    test('Test Store key is fine in debug, rejected in release', () {
      expect(
        revenueCatKeyProblem(key: 'test_x', isAndroid: true, isDebug: true),
        isNull,
      );
      expect(
        revenueCatKeyProblem(key: 'test_x', isAndroid: true, isDebug: false),
        isNotNull,
      );
    });

    test('empty key (build without dart-defines) is rejected', () {
      expect(revenueCatKeyProblem(key: '', isAndroid: true), contains('empty'));
    });

    test('Test Store / wrong-platform keys are rejected', () {
      expect(
        revenueCatKeyProblem(key: 'test_abc123', isAndroid: true),
        isNotNull,
      );
      expect(
        revenueCatKeyProblem(key: 'appl_abcdef', isAndroid: true),
        isNotNull,
      );
      expect(
        revenueCatKeyProblem(key: 'goog_abcdef', isAndroid: false),
        isNotNull,
      );
    });

    test('a goog_ key on Android / appl_ key on iOS passes', () {
      expect(revenueCatKeyProblem(key: 'goog_abcdef', isAndroid: true), isNull);
      expect(
        revenueCatKeyProblem(key: 'appl_abcdef', isAndroid: false),
        isNull,
      );
    });
  });

  test('every failure kind has user-facing copy (switch stays exhaustive)', () {
    // Guarded by the compiler in paywall_screen.dart; this documents which
    // failures are worth retrying vs reporting.
    final retryable = OfferingFailure.values.where((f) => f.isTransient);
    expect(
      retryable,
      unorderedEquals([
        OfferingFailure.network,
        OfferingFailure.notConfigured,
        OfferingFailure.unknown,
      ]),
    );
  });
}
