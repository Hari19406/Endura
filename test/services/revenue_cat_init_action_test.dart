/// RevenueCat identity rules: configure exactly once, the same user again only
/// refreshes, and a different user switches via logIn — never a second
/// configure (which would stack listeners and keep the old user's Pro).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/revenue_cat_service.dart';

void main() {
  test('first sign-in configures', () {
    expect(
      initActionFor(configured: false, identifiedUserId: null, userId: 'a'),
      RcInitAction.configure,
    );
  });

  test('startup + initialSession for the same user only refreshes', () {
    expect(
      initActionFor(configured: true, identifiedUserId: 'a', userId: 'a'),
      RcInitAction.refresh,
    );
  });

  test('a different account on the same device switches users', () {
    expect(
      initActionFor(configured: true, identifiedUserId: 'a', userId: 'b'),
      RcInitAction.switchUser,
    );
  });

  test(
    'signing back in after sign-out (anonymous) switches, not configures',
    () {
      expect(
        initActionFor(configured: true, identifiedUserId: null, userId: 'a'),
        RcInitAction.switchUser,
      );
    },
  );

  test('Pro status starts unknown, so it is never persisted as false', () {
    expect(RevenueCatService.hasKnownStatus, isFalse);
    expect(RevenueCatService.isProNotifier.value, isFalse);
  });
}
