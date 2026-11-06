/// Manage Plan's race times: entering one, the "Update your paces?" sheet and
/// what each answer does, and the tip built from the athlete's own runs.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/core/race_times.dart';
import 'package:run_app/engines/core/vdot_calculator.dart';
import 'package:run_app/engines/memory/engine_memory.dart';
import 'package:run_app/engines/memory/engine_memory_service.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/engines/plan/plan_store.dart';
import 'package:run_app/models/race_plan.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/screens/manage_plan_screen.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _fiveK = 20 * 60 + 38;
const _vdot = 48;

DateTime get _monday {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  return today.subtract(Duration(days: today.weekday - 1));
}

MaterializedDay _day(int weekday, int pace) => MaterializedDay(
  weekday: weekday,
  slot: MaterializedSlot.easy,
  intent: WorkoutIntent.aerobicBase,
  templateId: 't$weekday',
  workout: ResolvedWorkout(
    templateId: 't$weekday',
    name: 't$weekday',
    intent: WorkoutIntent.aerobicBase,
    phase: TrainingPhase.build,
    blocks: [
      ResolvedBlock(
        type: BlockType.main,
        distanceKm: 5,
        paceMinSecondsPerKm: pace,
        paceMaxSecondsPerKm: pace,
      ),
    ],
  ),
);

MaterializedPlan _plan() => MaterializedPlan(
  planId: 'plan-1',
  builtAt: _monday,
  builtFromVdot: _vdot,
  inputsFingerprint: 'fp',
  weeks: [
    for (var n = 1; n <= 3; n++)
      MaterializedWeek(
        weekNumber: n,
        phase: TrainingPhase.build,
        targetKm: 40,
        isCutback: false,
        isFrozen: false,
        days: [
          _day(0, pacesFor(_vdot).ePaceSecPerKm.$1),
          _day(4, pacesFor(_vdot).iPaceSecPerKm.$1),
        ],
      ),
  ],
);

Future<void> _seed({List<RaceTimeEntry>? times}) async {
  await EngineMemoryService().save(
    EngineMemory(
      vdotScore: _vdot,
      vdotIsProvisional: false,
      raceTimes:
          times ?? const [RaceTimeEntry(distance: '5k', seconds: _fiveK)],
      racePlan: RacePlan(
        goalRace: '10k',
        raceDate: _monday.add(const Duration(days: 21)),
        createdAt: _monday,
        startingWeeklyKm: 25,
        experienceLevel: 'intermediate',
        weeks: const [],
      ),
      materializedPlanId: 'plan-1',
    ),
    syncToCloud: false,
  );
  await PlanStore.instance.save(_plan());
}

Widget _host({
  Map<String, RecentBest> bests = const {},
  VoidCallback? onPlanChanged,
}) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ManagePlanScreen(
              onPlanChanged: onPlanChanged,
              loadRecentBests: () async => bests,
            ),
          ),
        ),
        child: const Text('open'),
      ),
    ),
  ),
);

Future<void> _open(WidgetTester tester, Widget host) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(host);
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// Adds a 10K by moving the sheet's minutes wheel away from its suggestion.
Future<void> _addTenK(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('race-time-row-10k')));
  await tester.pumpAndSettle();
  await tester.drag(
    find.byType(CupertinoPicker).at(1),
    const Offset(0, -160),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('race-time-save')));
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save Changes'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('lists every distance as its own row', (tester) async {
    await _seed();
    await _open(tester, _host());

    expect(find.text('YOUR RACE TIMES'), findsOneWidget);
    expect(find.text('20:38'), findsOneWidget);
    expect(find.text('+ Add time'), findsNWidgets(3));
  });

  testWidgets('a suggestion cannot be saved until the wheel moves', (
    tester,
  ) async {
    await _seed();
    await _open(tester, _host());

    await tester.tap(find.byKey(const ValueKey('race-time-row-10k')));
    await tester.pumpAndSettle();

    final button = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('race-time-save')),
    );
    expect(button.onPressed, isNull);
    expect(find.text('Scroll to your time'), findsOneWidget);
  });

  testWidgets('Update paces applies the times and re-prices the plan', (
    tester,
  ) async {
    await _seed();
    var changed = 0;
    await _open(tester, _host(onPlanChanged: () => changed++));

    await _addTenK(tester);
    expect(find.text('NEW'), findsOneWidget);
    await _save(tester);

    expect(find.text('Update your paces?'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('update-paces')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();

    final memory = await EngineMemoryService().load();
    expect(memory.raceTimes.map((t) => t.distance), ['5k', '10k']);
    final split = paceSplitFrom(memory.raceTimes)!;
    expect(memory.vdotScore, split.endurance);
    expect(memory.speedVdotOffset, split.speedOffset);
    expect(memory.tempoVdotOffset, split.tempoOffset);
    expect(memory.vdotAtPlanStart, split.endurance);
    expect(memory.vdotIsProvisional, isFalse);

    final plan = (await PlanStore.instance.load())!;
    expect(plan.builtFromVdot, split.endurance);
    expect(plan.speedVdotOffset, split.speedOffset);
    // Same days and distances; only the paces moved.
    expect(plan.weekByNumber(3)!.days.length, 2);
    expect(
      plan.weekByNumber(3)!.days.first.workout!.blocks.first.distanceKm,
      5,
    );
    expect(changed, 1);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('vdot_score'), split.endurance);
  });

  testWidgets('Save time only keeps the time and touches no pace', (
    tester,
  ) async {
    await _seed();
    await _open(tester, _host());

    await _addTenK(tester);
    await _save(tester);
    await tester.tap(find.byKey(const ValueKey('save-time-only')));
    await tester.pumpAndSettle();

    final memory = await EngineMemoryService().load();
    expect(memory.raceTimes.length, 2);
    expect(memory.vdotScore, _vdot);
    expect(memory.speedVdotOffset, 0);
    expect(memory.tempoVdotOffset, 0);

    final plan = (await PlanStore.instance.load())!;
    expect(plan.builtFromVdot, _vdot);
    expect(plan.speedVdotOffset, 0);
  });

  testWidgets('the sheet says which time each pace comes from', (tester) async {
    await _seed();
    await _open(tester, _host());

    await _addTenK(tester);
    await _save(tester);

    expect(find.text('From 5K'), findsOneWidget);
    expect(find.text('From 10K'), findsNWidgets(2));
    expect(find.textContaining('first workout that changes'), findsOneWidget);
  });

  group('top notice', () {
    Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 30 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('confirms Update paces with the first change, then leaves', (
      tester,
    ) async {
      await _seed();
      await _open(tester, _host());

      await _addTenK(tester);
      await _save(tester);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('update-paces')));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await pumpUntilFound(tester, find.text('Paces updated'));

      expect(find.text('Paces updated'), findsOneWidget);
      // The sheet may still be sliding away with the same sentence on it.
      expect(find.textContaining('first workout that changes'), findsWidgets);

      await tester.pumpAndSettle();
      expect(find.text('Paces updated'), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('confirms Save time only, and that paces stayed', (
      tester,
    ) async {
      await _seed();
      await _open(tester, _host());

      await _addTenK(tester);
      await _save(tester);
      await tester.tap(find.byKey(const ValueKey('save-time-only')));
      await pumpUntilFound(tester, find.text('10K time saved'));

      expect(find.text('10K time saved'), findsOneWidget);
      expect(find.text('Your paces stay the same.'), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('backing out of the sheet saves nothing', (tester) async {
    await _seed();
    await _open(tester, _host());

    await _addTenK(tester);
    await _save(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('Save Changes'), findsOneWidget);
    final memory = await EngineMemoryService().load();
    expect(memory.raceTimes.length, 1);
  });

  testWidgets('removing a time takes the row back to empty', (tester) async {
    await _seed();
    await _open(tester, _host());

    await tester.tap(find.byKey(const ValueKey('race-time-row-5k')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('race-time-remove')));
    await tester.pumpAndSettle();

    expect(find.text('20:38'), findsNothing);
    expect(find.text('+ Add time'), findsNWidgets(4));
  });

  group('tip from recent runs', () {
    final best = (seconds: 45 * 60 + 50, date: DateTime(2026, 11, 2));

    testWidgets('offers a faster effort, and Use fills the row', (
      tester,
    ) async {
      await _seed(
        times: const [
          RaceTimeEntry(distance: '5k', seconds: _fiveK),
          RaceTimeEntry(distance: '10k', seconds: 47 * 60),
        ],
      );
      await _open(tester, _host(bests: {'10k': best}));

      expect(find.textContaining('10K in 45:50'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('race-time-tip-use')));
      await tester.pumpAndSettle();

      expect(find.text('45:50'), findsOneWidget);
      expect(find.text('NEW'), findsOneWidget);
      expect(find.textContaining('10K in 45:50'), findsNothing);
    });

    testWidgets('stays away when the saved time is already faster', (
      tester,
    ) async {
      await _seed(
        times: const [RaceTimeEntry(distance: '10k', seconds: 44 * 60)],
      );
      await _open(tester, _host(bests: {'10k': best}));
      expect(find.byKey(const ValueKey('race-time-tip-use')), findsNothing);
    });

    testWidgets('dismissing it sticks for that effort', (tester) async {
      await _seed();
      await _open(tester, _host(bests: {'10k': best}));

      await tester.tap(find.byKey(const ValueKey('race-time-tip-dismiss')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('race-time-tip-use')), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('race_time_tip_dismissed_10k'), best.seconds);
    });
  });

  group('big gap', () {
    const times = [
      RaceTimeEntry(distance: '5k', seconds: _fiveK),
      RaceTimeEntry(distance: '10k', seconds: 49 * 60 + 30),
    ];

    testWidgets('tough day rules the weaker time out', (tester) async {
      await _seed(times: times);
      await _open(tester, _host());

      expect(find.textContaining('Was your 10K a normal day?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('gap-tough')));
      await tester.pumpAndSettle();

      expect(find.text('NOT USED'), findsOneWidget);
      expect(find.textContaining('a normal day?'), findsNothing);
    });

    testWidgets('real stops asking', (tester) async {
      await _seed(times: times);
      await _open(tester, _host());

      await tester.tap(find.byKey(const ValueKey('gap-real')));
      await tester.pumpAndSettle();

      expect(find.textContaining('a normal day?'), findsNothing);
      expect(find.text('NOT USED'), findsNothing);
    });
  });
}
