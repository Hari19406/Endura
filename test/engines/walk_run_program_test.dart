/// Intro to running: walk/run interval generation, the sub-30 Intro pacing,
/// and proof that the global VDOT floor and race plans are untouched.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/archetype_table.dart'
    show ExperienceLevel;
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/core/vdot_calculator.dart';
import 'package:run_app/engines/core/vdot_table.dart' show kVdotTable;
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/engines/plan/plan_materialization_coordinator.dart';
import 'package:run_app/engines/plan/plan_materializer.dart';
import 'package:run_app/engines/plan/plan_store.dart';
import 'package:run_app/engines/plan/walk_run_program.dart';
import 'package:run_app/engines/planner/race_plan_builder.dart';
import 'package:run_app/engines/runtime/vdot_adaptation_guard.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/plan_goal_copy.dart';
import 'package:run_app/widgets/workout_step_timeline.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 10, 19); // a Monday

MaterializedPlan _introPlan({
  int weeks = 10,
  List<int> days = const [0, 2, 4],
  int vdot = 30,
}) {
  final skeleton = RacePlanBuilder.build(
    currentWeeklyKm: 0,
    goalRace: kIntroGoalKey,
    raceDate: _now.add(Duration(days: weeks * 7)),
    experienceLevel: 'beginner',
    now: _now,
    durationWeeks: weeks,
    runsPerWeek: days.length,
  );
  return const PlanMaterializer().materialize(
    skeleton: skeleton,
    trainingDayIndices: days,
    longRunDayIndex: days.last,
    raceDistance: PlanMaterializationCoordinator.raceDistanceFrom(
      kIntroGoalKey,
    ),
    experienceLevel: ExperienceLevel.beginner,
    vdot: vdot,
    inputsFingerprint: 'intro-test',
    walkRun: true,
  );
}

void main() {
  group('stages', () {
    test('the longest run segment never shrinks and walking never grows', () {
      for (var i = 1; i < kWalkRunStages.length; i++) {
        final prev = kWalkRunStages[i - 1], cur = kWalkRunStages[i];
        expect(
          cur.runSeconds,
          greaterThanOrEqualTo(prev.runSeconds),
          reason: '$i',
        );
        expect(
          cur.walkToRunRatio,
          lessThanOrEqualTo(prev.walkToRunRatio),
          reason: '$i',
        );
      }
    });

    test('starts with 1-minute jogs and ends with 30 minutes nonstop', () {
      final first = kWalkRunStages.first, last = kWalkRunStages.last;
      expect(first.runSeconds, 60);
      expect(first.walkSeconds, greaterThan(first.runSeconds));
      expect(first.isContinuous, isFalse);
      expect(last.isContinuous, isTrue);
      expect(last.runSeconds, 30 * 60);
    });

    test('never advances more than one stage a week, at every plan length', () {
      for (var total = 1; total <= 20; total++) {
        expect(WalkRunProgram.stageIndexFor(1, total), 0, reason: '$total');
        for (var w = 2; w <= total; w++) {
          final step =
              WalkRunProgram.stageIndexFor(w, total) -
              WalkRunProgram.stageIndexFor(w - 1, total);
          expect(step, inInclusiveRange(0, 1), reason: '$total wk, week $w');
        }
      }
    });

    test('10 and 12 weeks reach 30 minutes nonstop; 6 weeks ends earlier', () {
      final last = kWalkRunStages.length - 1;
      expect(WalkRunProgram.stageIndexFor(10, 10), last);
      expect(WalkRunProgram.stageIndexFor(12, 12), last);
      expect(WalkRunProgram.stageIndexFor(6, 6), 5);
      expect(kWalkRunStages[5].runSeconds, 8 * 60);
      expect(kIntroPlanWeeks, contains(kIntroRecommendedWeeks));
    });
  });

  group('workout', () {
    test('a walk/run is warm-up walk, N × (jog + walk), cool-down walk', () {
      const stage = WalkRunStage(runSeconds: 60, walkSeconds: 90, reps: 8);
      final w = WalkRunProgram.workoutFor(stage: stage, vdot: 25);

      expect(w.templateId, kWalkRunTemplateId);
      expect(isWalkRunWorkout(w), isTrue);
      expect(w.intent, WorkoutIntent.aerobicBase);
      expect(w.blocks.map((b) => b.type).toList(), [
        BlockType.warmup,
        BlockType.main,
        BlockType.cooldown,
      ]);

      final main = w.blocks[1];
      expect(isWalkRunBlock(main), isTrue);
      expect(main.durationSeconds, 60);
      expect(main.reps, 8);
      expect(main.recoverySeconds, 90);
      expect(main.isRpeOnly, isTrue, reason: 'effort based, no pace pressure');

      for (final walk in [w.blocks.first, w.blocks.last]) {
        expect(walk.label, kBriskWalkLabel);
        expect(walk.durationSeconds, kWalkRunWarmupSeconds);
        expect(walk.isRpeOnly, isTrue);
      }

      // 5 min + 8 × 1 min jog + 7 × 1:30 walk + 5 min = 28:30.
      expect(w.estimatedDuration, const Duration(minutes: 28, seconds: 30));
      // Ground covered includes the walking, so a GPS track of this session
      // lands near the planned distance.
      expect(
        w.totalDistanceKm,
        closeTo(WalkRunProgram.sessionKm(stage, 25), 0.05),
      );
    });

    test('the last stage is one continuous easy run, no walk breaks', () {
      final w = WalkRunProgram.workoutFor(stage: kWalkRunStages.last, vdot: 25);
      final main = w.blocks[1];
      expect(main.reps, isNull);
      expect(main.recoverySeconds, isNull);
      expect(main.durationSeconds, 1800);
      expect(main.label, kContinuousRunLabel);
      expect(isWalkRunBlock(main), isFalse);
      expect(w.estimatedDuration, const Duration(minutes: 40));
    });

    test('survives the JSON round trip the plan store uses', () {
      final w = WalkRunProgram.workoutFor(stage: kWalkRunStages[3], vdot: 25);
      final back = ResolvedWorkout.fromJson(
        jsonDecode(jsonEncode(w.toJson())) as Map<String, dynamic>,
      );
      expect(back.templateId, kWalkRunTemplateId);
      expect(isWalkRunBlock(back.blocks[1]), isTrue);
      expect(back.blocks[1].reps, w.blocks[1].reps);
      expect(back.blocks[1].recoverySeconds, w.blocks[1].recoverySeconds);
      expect(back.estimatedDuration, w.estimatedDuration);
    });

    test('display helpers', () {
      final main = WalkRunProgram.workoutFor(
        stage: kWalkRunStages.first,
        vdot: 25,
      ).blocks[1];
      expect(walkRunQuantityLabel(main), '8 × 1 min');
      expect(walkRunWalkLabel(main), '1:30 walk');
      // Not a walk/run block → null, so stock formatting applies.
      const other = ResolvedBlock(
        type: BlockType.main,
        distanceKm: 1,
        paceMinSecondsPerKm: 240,
        paceMaxSecondsPerKm: 250,
        reps: 5,
        recoverySeconds: 90,
      );
      expect(walkRunQuantityLabel(other), isNull);
      expect(walkRunWalkLabel(other), isNull);
    });
  });

  group('Intro pacing below the global floor', () {
    test('matches the Daniels table at and above 30', () {
      for (final v in [30, 35, 45]) {
        expect(IntroPacing.jogBand(v), kVdotTable[v]!.ePaceSecPerKm);
      }
    });

    test(
      'keeps slowing below 30, continuously, and stays faster than a walk',
      () {
        for (var v = IntroPacing.minVdot + 1; v <= 40; v++) {
          expect(
            IntroPacing.jogSecPerKm(v),
            lessThan(IntroPacing.jogSecPerKm(v - 1)),
            reason: 'vdot $v',
          );
        }
        expect(
          IntroPacing.jogSecPerKm(IntroPacing.minVdot),
          lessThan(IntroPacing.walkSecPerKm),
        );
        // Clamped at the Intro floor, not extrapolated into a walk.
        expect(
          IntroPacing.jogBand(5),
          IntroPacing.jogBand(IntroPacing.minVdot),
        );
        expect(IntroPacing.startVdot, lessThan(30));
      },
    );

    test(
      'a stored floor VDOT means "nothing earned": pace from the start VDOT',
      () {
        expect(IntroPacing.effectiveVdot(30), IntroPacing.startVdot);
        expect(IntroPacing.effectiveVdot(36), 36);
      },
    );

    test('the global VDOT floor is unchanged for everyone else', () {
      // A 45-minute 5K is well below VDOT 30, and still floors at 30.
      expect(
        vdotFromPr(
          prTimeSeconds: 45 * 60,
          prDistanceKm: 5,
          confidence: PrConfidence.high,
        ),
        30,
      );
      expect(pacesFor(20).ePaceSecPerKm, kVdotTable[30]!.ePaceSecPerKm);
      // An Intro plan still records the clamped engine VDOT.
      expect(_introPlan(vdot: 30).builtFromVdot, 30);
    });
  });

  group('Intro plan', () {
    test('skeleton: every week base, no quality, no long run, no taper', () {
      final plan = RacePlanBuilder.build(
        currentWeeklyKm: 0,
        goalRace: kIntroGoalKey,
        raceDate: _now.add(const Duration(days: 70)),
        experienceLevel: 'beginner',
        now: _now,
        durationWeeks: 10,
        runsPerWeek: 3,
      );
      expect(plan.weeks.length, 10);
      for (final w in plan.weeks) {
        expect(w.phase, TrainingPhase.base);
        expect(w.qualityCount, 0);
        expect(w.hasLongRun, isFalse);
        expect(w.qualityCountOverride, isNull);
        expect(w.targetKm, greaterThan(0));
      }
      expect(plan.weeks.last.targetKm, greaterThan(plan.weeks.first.targetKm));
    });

    test('materialised: a walk/run on each training day, rest otherwise', () {
      final plan = _introPlan();
      expect(plan.weeks.length, 10);
      for (final w in plan.weeks) {
        expect(w.isCutback, isFalse);
        expect(w.phase, TrainingPhase.base);
        final sessions = w.days.where((d) => !d.isRest).toList();
        expect(sessions.map((d) => d.weekday).toList(), [0, 2, 4]);
        for (final d in sessions) {
          expect(d.slot, MaterializedSlot.easy);
          expect(d.templateId, kWalkRunTemplateId);
          expect(d.workout, isNotNull);
          expect(isWalkRunWorkout(d.workout!), isTrue);
        }
        expect(
          w.targetKm,
          closeTo(
            sessions.fold(0.0, (s, d) => s + d.workout!.totalDistanceKm),
            0.05,
          ),
        );
      }
      final first = plan.weeks.first.days.firstWhere((d) => !d.isRest).workout!;
      final last = plan.weeks.last.days.firstWhere((d) => !d.isRest).workout!;
      expect(first.blocks[1].durationSeconds, 60);
      expect(first.blocks[1].reps, 8);
      expect(last.blocks[1].durationSeconds, 1800);
      expect(last.blocks[1].reps, isNull);
    });

    test('never books more than 4 sessions, even on a 7-day schedule', () {
      final plan = _introPlan(days: const [0, 1, 2, 3, 4, 5, 6]);
      for (final w in plan.weeks) {
        expect(w.days.where((d) => !d.isRest).length, kIntroMaxRunsPerWeek);
      }
    });

    test('a frozen (completed) week carries over untouched on rebuild', () {
      final first = _introPlan();
      final frozen = first.copyWith(
        weeks: [
          first.weeks.first.copyWith(isFrozen: true, targetKm: 99),
          ...first.weeks.skip(1),
        ],
      );
      final skeleton = RacePlanBuilder.build(
        currentWeeklyKm: 0,
        goalRace: kIntroGoalKey,
        raceDate: _now.add(const Duration(days: 70)),
        experienceLevel: 'beginner',
        now: _now,
        durationWeeks: 10,
        runsPerWeek: 3,
      );
      final rebuilt = const PlanMaterializer().materialize(
        skeleton: skeleton,
        trainingDayIndices: const [0, 2, 4],
        longRunDayIndex: 4,
        raceDistance: RaceDistance.tenK,
        experienceLevel: ExperienceLevel.beginner,
        vdot: 30,
        inputsFingerprint: 'intro-test',
        previous: frozen,
        walkRun: true,
      );
      expect(rebuilt.weeks.first.targetKm, 99);
      expect(rebuilt.planId, first.planId);
    });

    test('no taper in the VDOT guard; open-ended copy (no countdown)', () {
      expect(
        VdotAdaptationGuard.taperWeeks(planWeeks: 10, goalRace: kIntroGoalKey),
        0,
      );
      expect(
        planGoalKindFor(
          goalRace: kIntroGoalKey,
          isFirstTimeRunner: false,
          hasRaceId: false,
        ),
        PlanGoalKind.fitness,
      );
      expect(goalDisplayLabel(kIntroGoalKey), 'Intro to running');
    });
  });

  group('persisted path (onboarding, Home self-heal, Manage Plan)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test(
      'the coordinator builds goal "intro" as walk/run and it reloads',
      () async {
        final skeleton = RacePlanBuilder.build(
          currentWeeklyKm: 0,
          goalRace: kIntroGoalKey,
          raceDate: _now.add(const Duration(days: 70)),
          experienceLevel: 'beginner',
          now: _now,
          durationWeeks: 10,
          runsPerWeek: 3,
        );
        await PlanMaterializationCoordinator.instance.buildAndStore(
          skeleton: skeleton,
          trainingDayIndices: const [1, 3, 5],
          longRunDayIndex: 5,
          goalRace: kIntroGoalKey,
          experienceLevel: 'beginner',
          vdot: 30,
        );
        final loaded = await PlanStore.instance.load();
        expect(loaded, isNotNull);
        for (final w in loaded!.weeks) {
          final sessions = w.days.where((d) => !d.isRest).toList();
          expect(sessions, hasLength(3));
          for (final d in sessions) {
            expect(isWalkRunWorkout(d.workout!), isTrue);
          }
        }
      },
    );
  });

  group('race plans are untouched', () {
    test(
      'a 5K plan never gets a walk/run and the resolver path is unchanged',
      () {
        final skeleton = RacePlanBuilder.build(
          currentWeeklyKm: 15,
          goalRace: '5k',
          raceDate: _now.add(const Duration(days: 70)),
          experienceLevel: 'beginner',
          now: _now,
          durationWeeks: 10,
          runsPerWeek: 3,
        );
        final plan = const PlanMaterializer().materialize(
          skeleton: skeleton,
          trainingDayIndices: const [0, 2, 5],
          longRunDayIndex: 5,
          raceDistance: RaceDistance.fiveK,
          experienceLevel: ExperienceLevel.beginner,
          vdot: 32,
          inputsFingerprint: '5k-test',
        );
        for (final w in plan.weeks) {
          for (final d in w.days) {
            expect(d.templateId, isNot(kWalkRunTemplateId));
          }
        }
        expect(plan.weeks.any((w) => w.phase == TrainingPhase.taper), isTrue);
        expect(
          plan.weeks.any(
            (w) => w.days.any((d) => d.slot == MaterializedSlot.longRun),
          ),
          isTrue,
        );
      },
    );
  });

  testWidgets('step timeline labels the walk/run segments', (tester) async {
    final w = WalkRunProgram.workoutFor(stage: kWalkRunStages.first, vdot: 25);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppColors.light]),
        home: Scaffold(
          body: SingleChildScrollView(child: WorkoutStepTimeline(workout: w)),
        ),
      ),
    );
    expect(find.text('WARM-UP WALK'), findsOneWidget);
    expect(find.text('RUN / WALK'), findsOneWidget);
    expect(find.text('COOL-DOWN WALK'), findsOneWidget);
    expect(find.text('8 × 1 min'), findsOneWidget);
    expect(find.text('1:30 walk'), findsOneWidget);
    expect(find.text('5 min'), findsNWidgets(2));
    // No pace window and no "recovery jog" copy on a walk/run.
    expect(find.textContaining('/km'), findsNothing);
    expect(find.textContaining('recovery'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
