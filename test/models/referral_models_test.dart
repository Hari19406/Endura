import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/referral_models.dart';

ReferralCode _code({
  String status = 'active',
  String? friendStatus,
  String? rewardStatus,
}) => ReferralCode(
  code: 'END-K7X92P',
  status: status,
  friendStatus: friendStatus,
  rewardStatus: rewardStatus,
);

void main() {
  group('code lists', () {
    const overview = ReferralOverview(
      enabled: true,
      rewardDays: 30,
      holdDays: 14,
      codeExpiryDays: 30,
      yearlyLimit: 20,
      usedThisYear: 0,
      maxActiveCodes: 10,
      canRedeem: false,
      successfulReferrals: 0,
      daysEarned: 0,
      codes: [
        ReferralCode(code: 'NEW', status: 'active'),
        ReferralCode(
          code: 'JOINED',
          status: 'redeemed',
          friendStatus: 'awaiting_payment',
        ),
        ReferralCode(code: 'OLD', status: 'active'),
        ReferralCode(code: 'LAPSED', status: 'expired'),
        ReferralCode(code: 'BLOCKED', status: 'disabled'),
        ReferralCode(
          code: 'REFUNDED',
          status: 'disabled',
          friendStatus: 'cancelled',
        ),
      ],
    );

    test('unused codes keep the server order, newest first', () {
      expect(overview.unusedCodes.map((c) => c.code), ['NEW', 'OLD']);
    });

    test('friends are only codes someone redeemed', () {
      expect(overview.redeemedCodes.map((c) => c.code), ['JOINED', 'REFUNDED']);
    });
  });

  group('code stage', () {
    test('an unused code is ready', () {
      expect(_code().stage, ReferralCodeStage.ready);
    });

    test('an unused code past its date is expired', () {
      expect(_code(status: 'expired').stage, ReferralCodeStage.expired);
    });

    test('a disabled code is rejected, even if it was redeemed', () {
      expect(_code(status: 'disabled').stage, ReferralCodeStage.rejected);
    });

    test('a redeemed code waits for the friend to pay', () {
      expect(
        _code(status: 'redeemed', friendStatus: 'awaiting_payment').stage,
        ReferralCodeStage.awaitingPayment,
      );
    });

    test('after payment the reward is pending, whatever its retry state', () {
      for (final rewardStatus in ['pending', 'processing', 'failed']) {
        expect(
          _code(
            status: 'redeemed',
            friendStatus: 'qualified',
            rewardStatus: rewardStatus,
          ).stage,
          ReferralCodeStage.rewardPending,
          reason: rewardStatus,
        );
      }
    });

    test('a granted reward is successful', () {
      expect(
        _code(
          status: 'redeemed',
          friendStatus: 'qualified',
          rewardStatus: 'granted',
        ).stage,
        ReferralCodeStage.successful,
      );
    });

    test('a refund rejects the referral', () {
      expect(
        _code(status: 'redeemed', friendStatus: 'cancelled').stage,
        ReferralCodeStage.rejected,
      );
      expect(
        _code(
          status: 'redeemed',
          friendStatus: 'qualified',
          rewardStatus: 'cancelled',
        ).stage,
        ReferralCodeStage.rejected,
      );
    });
  });

  group('overview parsing', () {
    test('reads what get_my_referrals returns', () {
      final overview = ReferralOverview.fromJson({
        'ok': true,
        'enabled': true,
        'reward_days': 30,
        'hold_days': 14,
        'code_expiry_days': 30,
        'yearly_limit': 20,
        'used_this_year': 2,
        'max_active_codes': 10,
        'can_redeem': false,
        'successful_referrals': 1,
        'days_earned': 60,
        'latest_granted_at': '2026-11-01T10:00:00+00:00',
        'codes': [
          {
            'code': 'END-K7X92P',
            'status': 'redeemed',
            'friend_status': 'qualified',
            'reward_status': 'pending',
            'reward_available_at': '2026-11-20T10:00:00+00:00',
          },
        ],
        'rewards': [
          {'role': 'friend', 'reward_days': 30, 'reward_status': 'granted'},
        ],
      });

      expect(overview.daysEarned, 60);
      expect(overview.usedThisYear, 2);
      expect(overview.latestGrantedAt, isNotNull);
      expect(overview.codes.single.stage, ReferralCodeStage.rewardPending);
      expect(overview.codes.single.rewardAvailableAt, isNotNull);
      expect(overview.rewards.single.isGranted, isTrue);
    });

    test('survives missing fields', () {
      final overview = ReferralOverview.fromJson(const {});
      expect(overview.enabled, isFalse);
      expect(overview.rewardDays, 30);
      expect(overview.codes, isEmpty);
    });
  });

  group('active reward', () {
    final now = DateTime(2026, 11, 7);
    ReferralOverview withRewards(List<ReferralReward> rewards) =>
        ReferralOverview(
          enabled: true,
          rewardDays: 30,
          holdDays: 14,
          codeExpiryDays: 30,
          yearlyLimit: 20,
          usedThisYear: 0,
          maxActiveCodes: 10,
          canRedeem: false,
          successfulReferrals: 0,
          daysEarned: 0,
          rewards: rewards,
        );

    test('is the latest granted expiry still ahead', () {
      final latest = DateTime(2027, 2, 1);
      final overview = withRewards([
        ReferralReward(
          role: 'friend',
          rewardDays: 30,
          status: 'granted',
          expiresAt: DateTime(2026, 12, 1),
        ),
        ReferralReward(
          role: 'referrer',
          rewardDays: 30,
          status: 'granted',
          expiresAt: latest,
        ),
      ]);
      expect(overview.activeRewardUntil(now), latest);
    });

    test('ignores expired, pending and cancelled rewards', () {
      final future = DateTime(2027, 2, 1);
      final overview = withRewards([
        ReferralReward(
          role: 'friend',
          rewardDays: 30,
          status: 'granted',
          expiresAt: DateTime(2026, 1, 1),
        ),
        ReferralReward(
          role: 'referrer',
          rewardDays: 30,
          status: 'pending',
          expiresAt: future,
        ),
        ReferralReward(
          role: 'referrer',
          rewardDays: 30,
          status: 'cancelled',
          expiresAt: future,
        ),
      ]);
      expect(overview.activeRewardUntil(now), isNull);
    });
  });

  group('results', () {
    test('a generated code carries the code', () {
      final result = GenerateCodeResult.fromJson(const {
        'ok': true,
        'code': 'END-K7X92P',
      });
      expect(result.ok, isTrue);
      expect(result.code, 'END-K7X92P');
    });

    test('a refused generate carries the reason and limit', () {
      final result = GenerateCodeResult.fromJson(const {
        'ok': false,
        'reason': 'too_many_active_codes',
        'limit': 10,
      });
      expect(result.ok, isFalse);
      expect(result.reason, 'too_many_active_codes');
      expect(result.limit, 10);
    });

    test('a refused redeem carries the reason', () {
      final result = RedeemCodeResult.fromJson(const {
        'ok': false,
        'reason': 'already_used',
      });
      expect(result.ok, isFalse);
      expect(result.reason, 'already_used');
    });
  });

  group('failure messages', () {
    test('every server reason has its own words', () {
      const reasons = [
        'invalid_code',
        'already_used',
        'expired',
        'code_unavailable',
        'own_code',
        'already_referred',
        'already_claimed',
        'account_not_eligible',
        'not_verified',
        'not_eligible',
        'too_many_attempts',
        'program_disabled',
        'not_authenticated',
        'too_many_active_codes',
        'yearly_limit_reached',
        kReferralFailureNetwork,
      ];
      final fallback = referralFailureMessage('something_unknown');
      for (final reason in reasons) {
        expect(referralFailureMessage(reason), isNot(fallback), reason: reason);
      }
    });

    test('limits appear in the message', () {
      expect(
        referralFailureMessage('too_many_active_codes', limit: 10),
        contains('10'),
      );
      expect(
        referralFailureMessage('yearly_limit_reached', limit: 20),
        contains('20'),
      );
    });

    test('copy speaks as we, never as a coach persona', () {
      final message = referralFailureMessage('invalid_code');
      expect(message, contains('We '));
      expect(message, isNot(contains('Max')));
    });
  });
}
