import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/referral_models.dart';
import 'package:run_app/services/referral_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Harness {
  final calls = <String>[];
  final params = <Map<String, dynamic>?>[];
  final shared = <String>[];
  int refreshes = 0;

  Map<String, dynamic> Function(String function) respond = (_) => {'ok': true};

  late final ReferralService service = ReferralService(
    rpc: (function, {params}) async {
      calls.add(function);
      this.params.add(params);
      return respond(function);
    },
    currentUserId: () => 'user-1',
    refreshEntitlements: () async => refreshes++,
    shareText: (message) async => shared.add(message),
    postRedeemChecks: const [Duration.zero, Duration.zero],
  );
}

Map<String, dynamic> _overview({String? latestGrantedAt, List? rewards}) => {
  'ok': true,
  'enabled': true,
  'latest_granted_at': latestGrantedAt,
  'codes': const [],
  'rewards': rewards ?? const [],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('invitation message', () {
    test('carries the real code and reward length', () {
      final message = referralInviteMessage(
        'END-K7X92P',
        rewardDays: 30,
        includePlayLink: false,
      );
      expect(message, contains('END-K7X92P'));
      expect(message, contains('30 days of Endura Pro'));
      expect(message, isNot(contains('play.google.com')));
    });

    test('adds the store link where it applies', () {
      final message = referralInviteMessage(
        'END-K7X92P',
        rewardDays: 30,
        includePlayLink: true,
      );
      expect(message, contains('id=com.hari.endura'));
    });
  });

  test('referrals are offered on Android and held back on iOS', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(referralsAvailableOnThisPlatform, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(referralsAvailableOnThisPlatform, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  group('generate', () {
    test('returns the code the server made', () async {
      final h = _Harness()..respond = (_) => {'ok': true, 'code': 'END-K7X92P'};
      final result = await h.service.generateCode();
      expect(result.code, 'END-K7X92P');
      expect(h.calls, ['generate_referral_code']);
    });

    test('a dropped connection becomes a network failure', () async {
      final service = ReferralService(
        rpc: (_, {params}) async => throw Exception('offline'),
        currentUserId: () => null,
      );
      final result = await service.generateCode();
      expect(result.ok, isFalse);
      expect(result.reason, kReferralFailureNetwork);
    });
  });

  group('redeem', () {
    test('sends only the code to the server', () async {
      final h = _Harness()
        ..respond = (function) => function == 'redeem_referral_code'
            ? {'ok': true, 'reward_days': 30}
            : _overview();
      final result = await h.service.redeem('END-K7X92P');
      expect(result.ok, isTrue);
      expect(h.calls.first, 'redeem_referral_code');
      expect(h.params.first, {'p_code': 'END-K7X92P'});
    });

    test('passes on why the server refused', () async {
      final h = _Harness()
        ..respond = (_) => {'ok': false, 'reason': 'already_used'};
      final result = await h.service.redeem('END-K7X92P');
      expect(result.ok, isFalse);
      expect(result.reason, 'already_used');
    });

    test('a dropped connection becomes a network failure', () async {
      final service = ReferralService(
        rpc: (_, {params}) async => throw Exception('offline'),
        currentUserId: () => null,
      );
      final result = await service.redeem('END-K7X92P');
      expect(result.reason, kReferralFailureNetwork);
    });

    test('checks back for the reward after redeeming', () async {
      final h = _Harness()
        ..respond = (function) => function == 'redeem_referral_code'
            ? {'ok': true}
            : _overview(
                latestGrantedAt: '2026-11-07T10:00:00+00:00',
                rewards: [
                  {'role': 'friend', 'reward_status': 'granted'},
                ],
              );
      await h.service.redeem('END-K7X92P');
      await pumpEventQueue();
      expect(h.calls, contains('get_my_referrals'));
      expect(h.refreshes, 1);
    });

    test('a refused code never checks for a reward', () async {
      final h = _Harness()
        ..respond = (_) => {'ok': false, 'reason': 'invalid_code'};
      await h.service.redeem('END-ZZZZZZ');
      await pumpEventQueue();
      expect(h.calls, ['redeem_referral_code']);
    });
  });

  group('share', () {
    test('shares the invitation with the code in it', () async {
      final h = _Harness();
      await h.service.shareCode('END-K7X92P', rewardDays: 30);
      expect(h.shared.single, contains('END-K7X92P'));
    });
  });

  group('entitlement sync', () {
    test(
      'refreshes RevenueCat once per new grant, not on every load',
      () async {
        final h = _Harness()
          ..respond = (_) =>
              _overview(latestGrantedAt: '2026-11-07T10:00:00+00:00');
        await h.service.loadOverview();
        await pumpEventQueue();
        await h.service.loadOverview();
        await pumpEventQueue();
        expect(h.refreshes, 1);

        h.respond = (_) =>
            _overview(latestGrantedAt: '2026-11-08T10:00:00+00:00');
        await h.service.loadOverview();
        await pumpEventQueue();
        expect(h.refreshes, 2);
      },
    );

    test('no grant means no refresh', () async {
      final h = _Harness()..respond = (_) => _overview();
      await h.service.loadOverview();
      await pumpEventQueue();
      expect(h.refreshes, 0);
    });

    test('a failed refresh is retried on the next load', () async {
      var attempts = 0;
      final service = ReferralService(
        rpc: (_, {params}) async =>
            _overview(latestGrantedAt: '2026-11-07T10:00:00+00:00'),
        currentUserId: () => 'user-1',
        refreshEntitlements: () async {
          attempts++;
          if (attempts == 1) throw Exception('store offline');
        },
      );
      await service.loadOverview();
      await pumpEventQueue();
      await service.loadOverview();
      await pumpEventQueue();
      expect(attempts, 2);
    });

    test('sync never throws, even when the server is unreachable', () async {
      final service = ReferralService(
        rpc: (_, {params}) async => throw Exception('offline'),
        currentUserId: () => 'user-1',
      );
      await expectLater(service.syncEntitlementIfNeeded(), completes);
    });
  });

  test('a load the server refuses throws, so the screen can offer a retry', () {
    final h = _Harness()
      ..respond = (_) => {'ok': false, 'reason': 'not_authenticated'};
    expect(h.service.loadOverview(), throwsStateError);
  });
}
