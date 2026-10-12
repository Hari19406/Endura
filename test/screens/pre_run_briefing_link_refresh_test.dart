/// Link Activity → Home refresh. PreRunBriefingScreen must link the picked run
/// to the plan day, fire `onPlanChanged` exactly once (Home's refresh hook —
/// now wired on the TODAY'S WORKOUT path as well as the day-tap path), and
/// pop back. Home's closure guards `mounted` and calls loadData().
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/engines/plan/plan_store.dart';
import 'package:run_app/models/scheduled_workout_context.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/screens/pre_run_briefing_screen.dart';
import 'package:run_app/services/coach_message_builder.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _builtAt = DateTime(2026, 10, 5); // Monday

ResolvedWorkout _tempo() => ResolvedWorkout(
  templateId: 'tempo',
  name: 'Tempo Run',
  intent: WorkoutIntent.threshold,
  phase: TrainingPhase.build,
  blocks: [
    ResolvedBlock(
      type: BlockType.main,
      distanceKm: 6,
      paceMinSecondsPerKm: 295,
      paceMaxSecondsPerKm: 305,
    ),
  ],
);

MaterializedPlan _plan() => MaterializedPlan(
  planId: 'p1',
  builtAt: _builtAt,
  builtFromVdot: 45,
  inputsFingerprint: 'fp',
  weeks: [
    MaterializedWeek(
      weekNumber: 1,
      phase: TrainingPhase.build,
      targetKm: 30,
      isCutback: false,
      isFrozen: false,
      days: [
        for (var wd = 0; wd < 7; wd++)
          wd == 2
              ? MaterializedDay(
                  weekday: 2,
                  slot: MaterializedSlot.quality1,
                  intent: WorkoutIntent.threshold,
                  templateId: 'tempo',
                  workout: _tempo(),
                )
              : MaterializedDay(weekday: wd, slot: MaterializedSlot.rest),
      ],
    ),
  ],
);

Future<void> _settle(WidgetTester t, Finder done) async {
  for (var i = 0; i < 100 && done.evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  sqfliteFfiInit();
  late Database db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 13,
        onCreate: (db, _) => DatabaseService.createSchemaForTesting(db),
      ),
    );
    DatabaseService.useDatabaseForTesting(db);
  });

  tearDown(() async {
    DatabaseService.useDatabaseForTesting(null);
    await db.close();
  });

  testWidgets('Link Activity links the run, fires onPlanChanged once, pops', (
    t,
  ) async {
    late int runId;
    await t.runAsync(() async {
      await PlanStore.instance.save(_plan());
      runId = await DatabaseService.instance.insertRun(
        RunRecord(
          distanceKm: 8,
          averagePace: '4:50',
          durationSeconds: 2320,
          date: DateTime(2026, 10, 7, 7),
          routePolyline: '',
          workoutType: 'free',
          rpe: 6,
        ),
      );
    });

    final workout = _tempo();
    final sched = ScheduledWorkoutContext.fromParts(
      planId: 'p1',
      planBuiltAt: _builtAt,
      weekNumber: 1,
      weekday: 2,
      workout: workout,
    );
    var refreshes = 0;

    t.view.devicePixelRatio = 1.0;
    t.view.physicalSize = const Size(800, 1600);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppColors.dark]),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PreRunBriefingScreen(
                      coachMessage: CoachMessage(
                        reflectionText: '',
                        acknowledgementText: '',
                        workoutTitle: 'Tempo Run',
                        workoutSteps: const [],
                        resolvedWorkout: workout,
                        workoutIntent: WorkoutIntent.threshold,
                      ),
                      onGoToRun: () {},
                      scheduledContext: sched,
                      // Same shape as Home's wiring.
                      onPlanChanged: () => refreshes++,
                    ),
                  ),
                ),
                child: const Text('open briefing'),
              ),
            ),
          ),
        ),
      ),
    );

    await t.tap(find.text('open briefing'));
    await _settle(t, find.text('Link Activity'));
    expect(find.text('Link Activity'), findsOneWidget);

    await t.ensureVisible(find.text('Link Activity'));
    await t.tap(find.text('Link Activity'));
    await _settle(t, find.text('8.0 km'));

    // Let the bottom sheet finish sliding in before tapping its row.
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('8.0 km'));
    await _settle(t, find.text('open briefing'));

    expect(refreshes, 1, reason: 'Home refresh hook fired once');
    expect(find.text('open briefing'), findsOneWidget, reason: 'popped');

    final plan = (await t.runAsync(() => PlanStore.instance.load()))!;
    final day = plan.weeks.single.days[2];
    expect(day.completion?.runId, '$runId');
    final run = (await t.runAsync(
      () => DatabaseService.instance.getRunById(runId),
    ))!;
    expect(run.scheduledDayId, sched.dayId);
  });
}
