import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/revenue_cat_service.dart';

void main() {
  test('not Pro means no details', () {
    expect(
      proDetailsFrom(
        isPro: false,
        activeSubscriptions: const [],
        expirationDate: null,
      ),
      isNull,
    );
  });

  test('a referral grant alone is promo only, with its expiry', () {
    final details = proDetailsFrom(
      isPro: true,
      activeSubscriptions: const ['rc_promo_endura_pro_custom'],
      expirationDate: '2026-12-07T10:00:00Z',
    )!;
    expect(details.isPromoOnly, isTrue);
    expect(details.expiresAt, DateTime.utc(2026, 12, 7, 10).toLocal());
  });

  test('a store subscription is not promo only', () {
    final details = proDetailsFrom(
      isPro: true,
      activeSubscriptions: const ['endura_pro:monthly'],
      expirationDate: '2026-12-07T10:00:00Z',
    )!;
    expect(details.isPromoOnly, isFalse);
  });

  test('a paying user who also earned a reward is not promo only', () {
    final details = proDetailsFrom(
      isPro: true,
      activeSubscriptions: const [
        'rc_promo_endura_pro_custom',
        'endura_pro:annual',
      ],
      expirationDate: '2027-12-07T10:00:00Z',
    )!;
    expect(details.isPromoOnly, isFalse);
  });

  test('a bad date is treated as unknown, not a crash', () {
    final details = proDetailsFrom(
      isPro: true,
      activeSubscriptions: const ['rc_promo_endura_pro_custom'],
      expirationDate: 'not a date',
    )!;
    expect(details.expiresAt, isNull);
  });
}
