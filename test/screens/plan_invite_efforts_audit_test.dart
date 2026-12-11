/// Manage Plan, Invite Friends and Best Efforts audit fixes: discard prompt
/// and pinned Save, miles, near race dates, large text, error / race / date
/// handling on Best Efforts, announced buttons, and the referral switch.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'dart:ui' show Tristate;
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/core/race_times.dart';
import 'package:run_app/engines/memory/engine_memory.dart';
import 'package:run_app/engines/memory/engine_memory_service.dart';
import 'package:run_app/models/race_plan.dart';
import 'package:run_app/screens/best_efforts_detail_screen.dart';
import 'package:run_app/screens/invite_friends_screen.dart';
import 'package:run_app/screens/manage_plan_screen.dart';
import 'package:run_app/services/best_efforts_service.dart';
import 'package:run_app/services/referral_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:run_app/utils/unit_utils.dart';
import 'package:run_app/widgets/redeem_referral_code_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home, {double scale = 1}) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: home,
);

void _phone(WidgetTester t, {double height = 2600}) {
  t.view.physicalSize = Size(375, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Future<void> _seedPlan({int raceInDays = 60}) async {
  final now = DateTime.now();
  await EngineMemoryService().save(
    EngineMemory(
      vdotScore: 48,
      vdotIsProvisional: false,
      raceTimes: const [
        RaceTimeEntry(distance: '5k', seconds: 1238),
        RaceTimeEntry(distance: 'half', seconds: 5700),
      ],
      racePlan: RacePlan(
        goalRace: 'half_marathon',
        raceDate: now.add(Duration(days: raceInDays)),
        createdAt: now,
        startingWeeklyKm: 25,
        experienceLevel: 'intermediate',
        weeks: const [],
      ),
    ),
    syncToCloud: false,
  );
}

Future<void> _openManage(WidgetTester t, {double scale = 1}) async {
  _phone(t);
  await t.pumpWidget(
    _app(
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    ManagePlanScreen(loadRecentBests: () async => const {}),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
      scale: scale,
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

BestEffortRecord _rec(String id, DistanceCategory c, int secs, DateTime at) =>
    BestEffortRecord(
      id: id,
      runId: id,
      category: c,
      elapsedSeconds: secs,
      recordedAt: at,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'runs_per_week': 4}));

  group('Manage Plan', () {
    testWidgets('Save appears only when something changed; back asks first', (
      t,
    ) async {
      await _seedPlan();
      await _openManage(t);
      expect(find.byKey(const Key('save-changes')), findsNothing);

      await t.pageBack(); // nothing changed: leaves straight away
      await t.pumpAndSettle();
      expect(find.text('Manage Plan'), findsNothing);

      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('goal-5k')));
      await t.pump();
      expect(find.byKey(const Key('save-changes')), findsOneWidget);

      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await t.tap(find.text('Keep editing'));
      await t.pumpAndSettle();
      expect(find.text('Manage Plan'), findsOneWidget);

      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('discard-plan-changes')));
      await t.pumpAndSettle();
      expect(find.text('Manage Plan'), findsNothing);
    });

    testWidgets('weekly volume follows the miles setting', (t) async {
      UnitUtils.useMilesNotifier.value = true;
      addTearDown(() => UnitUtils.useMilesNotifier.value = false);
      await _seedPlan();
      await _openManage(t);
      expect(find.text('16 mi'), findsOneWidget); // 25 km
      expect(find.text('25 km'), findsNothing);
    });

    testWidgets('a race inside 14 days still opens the date picker', (t) async {
      await _seedPlan(raceInDays: 10);
      await _openManage(t);
      await t.tap(find.byKey(const Key('race-date-card')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('OK'), findsOneWidget);
    });

    testWidgets('choices are announced with their state', (t) async {
      final handle = t.ensureSemantics();
      await _seedPlan();
      await _openManage(t);
      expect(find.byTooltip('Back'), findsOneWidget);
      final goal = t.getSemantics(
        find.byKey(const ValueKey('goal-half_marathon')),
      );
      expect(goal.label, isNotEmpty);
      expect(goal.flagsCollection.isSelected, Tristate.isTrue);
      expect(find.bySemanticsLabel(RegExp('not a training day')), findsWidgets);
      expect(find.bySemanticsLabel('Monday'), findsOneWidget);
      handle.dispose();
    });

    for (final s in [1.5, 2.0]) {
      testWidgets('no overflow at ${s}x text', (t) async {
        await _seedPlan();
        await _openManage(t, scale: s);
        expect(t.takeException(), isNull);
      });
    }
  });

  group('Best Efforts', () {
    Widget screen({
      required Future<List<BestEffortRecord>> Function(DistanceCategory) load,
      DistanceCategory initial = DistanceCategory.k5,
      Future<RunRecord?> Function(int)? loadRun,
      double scale = 1,
    }) => _app(
      BestEffortsDetailScreen(
        initialCategory: initial,
        loadEntries: load,
        loadRun: loadRun ?? (id) async => null,
        loadRunBestEfforts: (_) async => const [],
      ),
      scale: scale,
    );

    testWidgets('a failed load says so and Try again recovers', (t) async {
      _phone(t, height: 760);
      var fail = true;
      await t.pumpWidget(
        screen(
          load: (c) async {
            if (fail) throw Exception('db');
            return [_rec('1', c, 1500, DateTime.now())];
          },
        ),
      );
      await t.pumpAndSettle();
      expect(find.text("Couldn't load your 5K efforts."), findsOneWidget);
      fail = false;
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.text('25:00'), findsOneWidget);
    });

    testWidgets('a slow earlier tab never replaces the current one', (t) async {
      _phone(t, height: 760);
      final slow = Completer<List<BestEffortRecord>>();
      await t.pumpWidget(
        screen(
          load: (c) => c == DistanceCategory.k5
              ? slow.future
              : Future.value([_rec('x', c, 3000, DateTime.now())]),
        ),
      );
      await t.pump();
      await t.tap(find.text('10K'));
      await t.pumpAndSettle();
      expect(find.text('50:00'), findsOneWidget);
      slow.complete([_rec('y', DistanceCategory.k5, 1500, DateTime.now())]);
      await t.pumpAndSettle();
      expect(find.text('50:00'), findsOneWidget);
      expect(find.text('25:00'), findsNothing);
    });

    testWidgets('dates are calendar days; older ones use the phone format', (
      t,
    ) async {
      _phone(t, height: 900);
      final now = DateTime.now();
      final yesterdayLate = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(minutes: 1)); // 23:59 yesterday
      await t.pumpWidget(
        screen(
          load: (c) async => [
            _rec('1', c, 1500, yesterdayLate),
            _rec('2', c, 1600, DateTime(2026, 1, 3)),
          ],
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Jan 3, 2026'), findsOneWidget);
    });

    testWidgets('empty state explains how efforts appear', (t) async {
      _phone(t, height: 760);
      await t.pumpWidget(screen(load: (c) async => const []));
      await t.pumpAndSettle();
      expect(
        find.textContaining('No efforts recorded yet for 5K'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Any run that covers 5K counts'),
        findsOneWidget,
      );
    });

    testWidgets('a run that is gone says so; rows are announced', (t) async {
      final handle = t.ensureSemantics();
      _phone(t, height: 760);
      await t.pumpWidget(
        screen(load: (c) async => [_rec('42', c, 1500, DateTime.now())]),
      );
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp(r'^Rank 1, 25:00')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('effort-row-42')));
      await t.pumpAndSettle();
      expect(
        find.text("That run isn't on this phone any more."),
        findsOneWidget,
      );
      handle.dispose();
    });

    for (final s in [1.5, 2.0]) {
      testWidgets('no overflow at ${s}x text', (t) async {
        _phone(t, height: 760);
        await t.pumpWidget(
          screen(
            initial: DistanceCategory.half,
            scale: s,
            load: (c) async => [
              _rec(
                '1',
                c,
                5700,
                DateTime.now().subtract(const Duration(days: 3)),
              ),
              _rec('2', c, 5900, DateTime(2026, 1, 3)),
            ],
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });

  group('Invite Friends', () {
    ReferralService service() => ReferralService(
      rpc: (fn, {params}) async => {
        'ok': true,
        'enabled': true,
        'reward_days': 30,
        'hold_days': 14,
        'code_expiry_days': 30,
        'yearly_limit': 20,
        'used_this_year': 3,
        'max_active_codes': 10,
        'can_redeem': true,
        'successful_referrals': 2,
        'days_earned': 60,
        'codes': [
          {
            'code': 'END-K7X92P',
            'status': 'active',
            'expires_at': '2030-01-01T00:00:00Z',
          },
          {
            'code': 'END-W6D31G',
            'status': 'active',
            'expires_at': '2030-01-01T00:00:00Z',
          },
        ],
        'rewards': [],
      },
      currentUserId: () => null,
      refreshEntitlements: () async {},
      shareText: (m) async {},
      postRedeemChecks: const [],
    );

    testWidgets('buttons and fields are announced; yearly count is up top', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      _phone(t);
      await t.pumpWidget(_app(InviteFriendsScreen(service: service())));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('Share invite')), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.byKey(const Key('referral-yearly-count')), findsOneWidget);
      expect(find.text('3 of 20 referrals used this year'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('1 other unused code')),
        findsOneWidget,
      );

      await t.tap(find.byKey(const Key('referral-have-code')));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('Referral code')), findsWidgets);
      expect(
        t.getSize(find.byKey(const Key('referral-code-apply'))).height,
        greaterThanOrEqualTo(48),
      );
      handle.dispose();
    });

    testWidgets('shows loading shapes first', (t) async {
      _phone(t);
      final gate = Completer<void>();
      final svc = ReferralService(
        rpc: (fn, {params}) async {
          await gate.future;
          return {'ok': true, 'enabled': false};
        },
        currentUserId: () => null,
        refreshEntitlements: () async {},
        shareText: (m) async {},
        postRedeemChecks: const [],
      );
      await t.pumpWidget(_app(InviteFriendsScreen(service: svc)));
      await t.pump();
      expect(find.byKey(const Key('invite-skeleton')), findsOneWidget);
      gate.complete();
      await t.pumpAndSettle();
    });

    for (final s in [1.5, 2.0]) {
      testWidgets('no overflow at ${s}x text', (t) async {
        _phone(t);
        await t.pumpWidget(
          _app(InviteFriendsScreen(service: service()), scale: s),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }

    test('the entry points follow the referral switch', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      referralsLive = false;
      expect(referralsAvailableOnThisPlatform, isFalse);
      referralsLive = true;
      expect(referralsAvailableOnThisPlatform, isTrue);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  // Keeps the import used: the sheet is opened through the screen above.
  test('redeem sheet entry point exists', () {
    expect(showRedeemReferralCodeSheet, isNotNull);
  });
}
