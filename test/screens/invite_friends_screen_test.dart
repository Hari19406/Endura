import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/invite_friends_screen.dart';
import 'package:run_app/services/referral_service.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _overview({
  bool enabled = true,
  bool canRedeem = false,
  int successful = 0,
  int days = 0,
  List<Map<String, dynamic>> codes = const [],
  List<Map<String, dynamic>> rewards = const [],
}) => {
  'ok': true,
  'enabled': enabled,
  'reward_days': 30,
  'hold_days': 14,
  'code_expiry_days': 30,
  'yearly_limit': 20,
  'used_this_year': 3,
  'max_active_codes': 10,
  'can_redeem': canRedeem,
  'successful_referrals': successful,
  'days_earned': days,
  'codes': codes,
  'rewards': rewards,
};

const _readyCode = {
  'code': 'END-K7X92P',
  'status': 'active',
  'expires_at': '2030-01-01T00:00:00Z',
};

class _Harness {
  Map<String, dynamic> overview;
  Map<String, dynamic> generate = const {'ok': true, 'code': 'END-N2Q84T'};
  Map<String, dynamic> redeem = const {'ok': true};
  bool failLoad = false;
  final shared = <String>[];
  final calls = <String>[];

  _Harness(this.overview);

  late final service = ReferralService(
    rpc: (function, {params}) async {
      calls.add(function);
      if (function == 'generate_referral_code') return generate;
      if (function == 'redeem_referral_code') return redeem;
      if (failLoad) throw Exception('offline');
      return overview;
    },
    currentUserId: () => null,
    refreshEntitlements: () async {},
    shareText: (message) async => shared.add(message),
    postRedeemChecks: const [],
  );
}

Future<void> _pump(WidgetTester tester, _Harness h) async {
  tester.view.physicalSize = const Size(1000, 4000);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: InviteFriendsScreen(service: h.service),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows the programme to everyone, with live numbers', (
    tester,
  ) async {
    await _pump(tester, _Harness(_overview(successful: 2, days: 90)));

    expect(find.text('Run together. Grow together.'), findsOneWidget);
    expect(find.textContaining('They get 30 days'), findsOneWidget);
    expect(find.textContaining('14 days after they subscribe'), findsOneWidget);
    expect(find.text('Generate referral code'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('90'), findsOneWidget);
    expect(find.textContaining('3 of 20 referrals'), findsOneWidget);
  });

  testWidgets('tells paid subscribers billing is not paused', (tester) async {
    await _pump(tester, _Harness(_overview()));
    expect(find.textContaining("your billing isn't paused"), findsOneWidget);
  });

  testWidgets('generating a code shows it, ready to share', (tester) async {
    final h = _Harness(_overview());
    await _pump(tester, h);
    expect(find.text('Each code works for one friend.'), findsOneWidget);
    expect(find.byKey(const Key('referral-invite-card')), findsNothing);

    h.overview = _overview(codes: [_readyCode]);
    await tester.tap(find.byKey(const Key('referral-generate')));
    await tester.pumpAndSettle();

    expect(h.calls, contains('generate_referral_code'));
    expect(find.text('END-K7X92P'), findsOneWidget);
    expect(find.byKey(const Key('referral-share')), findsOneWidget);
    expect(find.byKey(const Key('referral-generate')), findsNothing);
    expect(find.byKey(const Key('referral-invite-another')), findsOneWidget);
  });

  testWidgets('only the newest unused code shows until older ones are opened', (
    tester,
  ) async {
    final h = _Harness(
      _overview(
        codes: const [
          _readyCode,
          {'code': 'END-W6D31G', 'status': 'active'},
          {'code': 'END-F2J75S', 'status': 'active'},
        ],
      ),
    );
    await _pump(tester, h);

    expect(find.text('END-K7X92P'), findsOneWidget);
    expect(find.text('END-W6D31G'), findsNothing);
    expect(find.text('END-F2J75S'), findsNothing);
    expect(find.text('2 other unused codes'), findsOneWidget);

    await tester.tap(find.byKey(const Key('referral-older-codes')));
    await tester.pump();
    expect(find.text('END-W6D31G'), findsOneWidget);
    expect(find.text('END-F2J75S'), findsOneWidget);

    // An older code still shares itself, not the newest one.
    await tester.tap(find.byTooltip('Share invitation').first);
    await tester.pump();
    expect(h.shared.single, contains('END-W6D31G'));
  });

  testWidgets('a single unused code offers no folded section', (tester) async {
    await _pump(tester, _Harness(_overview(codes: [_readyCode])));
    expect(find.byKey(const Key('referral-older-codes')), findsNothing);
  });

  testWidgets('inviting another friend moves to the new code', (tester) async {
    final h = _Harness(_overview(codes: [_readyCode]));
    await _pump(tester, h);

    h.overview = _overview(
      codes: const [
        {'code': 'END-N2Q84T', 'status': 'active'},
        _readyCode,
      ],
    );
    await tester.tap(find.byKey(const Key('referral-invite-another')));
    await tester.pump();
    await tester.pump();

    expect(h.calls, contains('generate_referral_code'));
    expect(find.text('END-N2Q84T'), findsOneWidget);
    expect(find.text('END-K7X92P'), findsNothing);
    expect(find.text('1 other unused code'), findsOneWidget);
    expect(find.textContaining('earlier one still works'), findsOneWidget);
  });

  testWidgets('a refused invite explains why and keeps the current code', (
    tester,
  ) async {
    final h = _Harness(_overview(codes: [_readyCode]))
      ..generate = const {
        'ok': false,
        'reason': 'too_many_active_codes',
        'limit': 10,
      };
    await _pump(tester, h);

    await tester.tap(find.byKey(const Key('referral-invite-another')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('10 unused codes'), findsOneWidget);
    expect(find.text('END-K7X92P'), findsOneWidget);
  });

  testWidgets('a refused generate explains why', (tester) async {
    final h = _Harness(_overview())
      ..generate = const {
        'ok': false,
        'reason': 'too_many_active_codes',
        'limit': 10,
      };
    await _pump(tester, h);

    await tester.tap(find.byKey(const Key('referral-generate')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('10 unused codes'), findsOneWidget);
  });

  testWidgets('sharing sends the invitation with this code', (tester) async {
    final h = _Harness(_overview(codes: [_readyCode]));
    await _pump(tester, h);

    await tester.tap(find.byKey(const Key('referral-share')));
    await tester.pump();

    expect(h.shared.single, contains('END-K7X92P'));
    expect(h.shared.single, contains('30 days of Endura Pro'));
  });

  testWidgets('copying puts the code on the clipboard', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pump(tester, _Harness(_overview(codes: [_readyCode])));
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();

    expect(copied, 'END-K7X92P');
    expect(find.text('Code copied'), findsOneWidget);
  });

  testWidgets('friends show their status; codes nobody used do not appear', (
    tester,
  ) async {
    await _pump(
      tester,
      _Harness(
        _overview(
          codes: const [
            {
              'code': 'END-M4T82Q',
              'status': 'redeemed',
              'friend_status': 'awaiting_payment',
            },
            {
              'code': 'END-P9W51X',
              'status': 'redeemed',
              'friend_status': 'qualified',
              'reward_status': 'pending',
              'reward_available_at': '2030-01-15T00:00:00Z',
            },
            {
              'code': 'END-H3R62N',
              'status': 'redeemed',
              'friend_status': 'qualified',
              'reward_status': 'granted',
            },
            {
              'code': 'END-C7Y24D',
              'status': 'redeemed',
              'friend_status': 'cancelled',
            },
            {'code': 'END-Z8C47L', 'status': 'expired'},
            {'code': 'END-B5V93K', 'status': 'disabled'},
          ],
        ),
      ),
    );

    expect(find.text('Friend joined'), findsOneWidget);
    expect(find.text('Friend subscribed'), findsOneWidget);
    expect(find.textContaining('arrive around'), findsOneWidget);
    expect(find.text('Successful'), findsOneWidget);
    expect(find.text('Not eligible'), findsOneWidget);
    expect(find.text('END-Z8C47L'), findsNothing);
    expect(find.text('END-B5V93K'), findsNothing);
    expect(find.text('Generate referral code'), findsOneWidget);
    expect(find.byTooltip('Share invitation'), findsNothing);
    expect(find.byTooltip('Copy code'), findsNothing);
  });

  testWidgets('a paused programme stops offering codes to share', (
    tester,
  ) async {
    await _pump(
      tester,
      _Harness(_overview(enabled: false, codes: [_readyCode])),
    );
    expect(find.byKey(const Key('referral-invite-card')), findsNothing);
    expect(find.text('END-K7X92P'), findsNothing);
  });

  testWidgets('the screen fits a small phone with every section filled', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: InviteFriendsScreen(
          service: _Harness(
            _overview(
              codes: const [
                _readyCode,
                {'code': 'END-W6D31G', 'status': 'active'},
                {
                  'code': 'END-P9W51X',
                  'status': 'redeemed',
                  'friend_status': 'qualified',
                  'reward_status': 'pending',
                },
              ],
            ),
          ).service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('referral-older-codes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('referral-older-codes')));
    await tester.pump();

    expect(find.text('END-W6D31G'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rewards show their state and the active entitlement', (
    tester,
  ) async {
    await _pump(
      tester,
      _Harness(
        _overview(
          rewards: const [
            {
              'role': 'referrer',
              'reward_days': 30,
              'reward_status': 'granted',
              'expires_at': '2099-02-01T12:00:00Z',
            },
            {'role': 'friend', 'reward_days': 30, 'reward_status': 'pending'},
            {'role': 'referrer', 'reward_days': 30, 'reward_status': 'failed'},
          ],
        ),
      ),
    );

    expect(find.byKey(const Key('referral-active-reward')), findsOneWidget);
    expect(find.textContaining('Free Endura Pro until'), findsOneWidget);
    expect(find.textContaining('+30 days'), findsOneWidget);
    expect(find.text('Welcome reward'), findsOneWidget);
    // A reward stuck on a RevenueCat failure is still coming, not an error.
    expect(find.text('On its way'), findsNWidgets(2));
  });

  testWidgets('code entry only appears for accounts that can still redeem', (
    tester,
  ) async {
    await _pump(tester, _Harness(_overview(canRedeem: false)));
    expect(find.byKey(const Key('referral-have-code')), findsNothing);
  });

  testWidgets('entering a good code confirms and refreshes', (tester) async {
    final h = _Harness(_overview(canRedeem: true));
    await _pump(tester, h);

    await tester.tap(find.byKey(const Key('referral-have-code')));
    await tester.pumpAndSettle();
    h.overview = _overview(canRedeem: false);

    await tester.enterText(
      find.byKey(const Key('referral-code-field')),
      'END-K7X92P',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('referral-code-apply')));
    await tester.pumpAndSettle();

    expect(h.calls, contains('redeem_referral_code'));
    expect(find.textContaining('are on the way'), findsOneWidget);
    expect(find.byKey(const Key('referral-have-code')), findsNothing);
  });

  testWidgets('a refused code explains why and stays open to retry', (
    tester,
  ) async {
    final h = _Harness(_overview(canRedeem: true))
      ..redeem = const {'ok': false, 'reason': 'already_used'};
    await _pump(tester, h);

    await tester.tap(find.byKey(const Key('referral-have-code')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('referral-code-field')),
      'END-K7X92P',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('referral-code-apply')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('referral-code-error')), findsOneWidget);
    expect(find.textContaining('already been used'), findsOneWidget);
    expect(find.byKey(const Key('referral-code-field')), findsOneWidget);

    // Typing again clears the error.
    await tester.enterText(
      find.byKey(const Key('referral-code-field')),
      'END-M4T82Q',
    );
    await tester.pump();
    expect(find.byKey(const Key('referral-code-error')), findsNothing);
  });

  testWidgets('Apply does nothing until something is typed', (tester) async {
    final h = _Harness(_overview(canRedeem: true));
    await _pump(tester, h);

    await tester.tap(find.byKey(const Key('referral-have-code')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('referral-code-apply')));
    await tester.pump();

    expect(h.calls, isNot(contains('redeem_referral_code')));
  });

  testWidgets('a paused programme hides Generate and says so', (tester) async {
    await _pump(tester, _Harness(_overview(enabled: false)));
    expect(find.byKey(const Key('referral-generate')), findsNothing);
    expect(find.text('Referrals are paused right now.'), findsOneWidget);
  });

  testWidgets('a failed load offers a retry that works', (tester) async {
    final h = _Harness(_overview())..failLoad = true;
    await _pump(tester, h);
    expect(find.text("We couldn't load your referrals."), findsOneWidget);

    h.failLoad = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Run together. Grow together.'), findsOneWidget);
  });
}
