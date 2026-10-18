/// Run faster: no race date, Q1 tempo + Q2 intervals, every pace scaled from
/// the athlete's required baseline time. Race plans stay untouched.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/archetype_table.dart'
    show ExperienceLevel;
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/core/pace_table.dart';
import 'package:run_app/engines/core/vdot_calculator.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/engines/plan/plan_materialization_coordinator.dart';
import 'package:run_app/engines/plan/plan_materializer.dart';
import 'package:run_app/engines/plan/run_faster_targets.dart';
import 'package:run_app/engines/planner/race_plan_builder.dart';
import 'package:run_app/engines/runtime/vdot_adaptation_guard.dart';
import 'package:run_app/models/race_plan.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/utils/plan_goal_copy.dart';

final _now = DateTime(2026, 10, 19); // a Monday

int _vdot5k(int minutes, [int seconds = 0]) => vdotFromPr(
  prTimeSeconds: minutes * 60 + seconds,
  prDistanceKm: 5,
  confidence: PrConfidence.high,
);

RacePlan _skeleton({
  int weeks = 12,
  String exp = 'intermediate',
  int runs = 4,
}) => RacePlanBuilder.build(
  currentWeeklyKm: 30,
  goalRace: kRunFasterGoalKey,
  raceDate: _now.add(Duration(days: weeks * 7)),
  experienceLevel: exp,
  now: _now,
  durationWeeks: weeks,
  runsPerWeek: runs,
);

MaterializedPlan _plan({
  int weeks = 12,
  String exp = 'intermediate',
  List<int> days = const [1, 3, 4, 6],
  int longRunDay = 6,
  required int vdot,
}) => const PlanMaterializer().materialize(
  skeleton: _skeleton(weeks: weeks, exp: exp, runs: days.length),
  trainingDayIndices: days,
  longRunDayIndex: longRunDay,
  raceDistance: PlanMaterializationCoordinator.raceDistanceFrom(
    kRunFasterGoalKey,
  ),
  experienceLevel: PlanMaterializationCoordinator.experienceLevelFrom(exp),
  vdot: vdot,
  inputsFingerprint: 'run-faster-test',
);

ResolvedBlock _mainBlock(MaterializedDay d) =>
    d.workout!.blocks.firstWhere((b) => b.type == BlockType.main);

void main() {
  group('pace scaling from the baseline time', () {
    test('a faster baseline gives faster tempo and interval paces', () {
      final slow = RunFasterTargets.forVdot(_vdot5k(27));
      final mid = RunFasterTargets.forVdot(_vdot5k(23));
      final fast = RunFasterTargets.forVdot(_vdot5k(19));
      expect(slow.vdot, lessThan(mid.vdot));
      expect(mid.vdot, lessThan(fast.vdot));
      for (final (a, b) in [(slow, mid), (mid, fast)]) {
        expect(b.tempo.minSecondsPerKm, lessThan(a.tempo.minSecondsPerKm));
        expect(
          b.interval.minSecondsPerKm,
          lessThan(a.interval.minSecondsPerKm),
        );
      }
    });

    test(
      'Q2 intervals are faster than Q1 tempo; both match the pace table',
      () {
        for (final v in [32, 40, 50, 60]) {
          final t = RunFasterTargets.forVdot(v);
          expect(t.interval.maxSecondsPerKm, lessThan(t.tempo.minSecondsPerKm));
          final table = PaceTable(v);
          expect(
            t.tempo.minSecondsPerKm,
            table.resolve(PaceZone.tempo).minSecondsPerKm,
          );
          expect(
            t.interval.minSecondsPerKm,
            table.resolve(PaceZone.vo2Intervals).minSecondsPerKm,
          );
        }
      },
    );

    test('does not lower the global VDOT floor', () {
      expect(RunFasterTargets.forVdot(20).vdot, 30);
    });
  });

  group('skeleton', () {
    for (final weeks in kRunFasterPlanWeeks) {
      test('$weeks weeks: two base weeks, then build; no peak, no taper', () {
        final plan = _skeleton(weeks: weeks);
        expect(plan.weeks.length, weeks);
        for (final w in plan.weeks) {
          expect(w.phase, isNot(TrainingPhase.taper));
          expect(w.phase, isNot(TrainingPhase.peak));
          final expected = w.week <= kRunFasterBaseWeeks
              ? TrainingPhase.base
              : TrainingPhase.build;
          expect(w.phase, expected, reason: 'week ${w.week}');
          final cutback = w.week % 4 == 0;
          expect(
            w.qualityCountOverride,
            !cutback && w.phase == TrainingPhase.build
                ? kRunFasterQualitySessions
                : isNull,
            reason: 'week ${w.week}',
          );
          expect(w.hasLongRun, isTrue);
        }
      });
    }

    test('the override survives the engine-memory JSON round trip', () {
      final plan = _skeleton();
      final back = RacePlan.fromJson(
        jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>,
      );
      expect(
        back.weeks.map((w) => w.qualityCountOverride).toList(),
        plan.weeks.map((w) => w.qualityCountOverride).toList(),
      );
    });

    test('race plans never carry the override (byte-identical JSON shape)', () {
      for (final goal in [
        '5k',
        '10k',
        'half_marathon',
        'marathon',
        'fitness',
      ]) {
        final plan = RacePlanBuilder.build(
          currentWeeklyKm: 30,
          goalRace: goal,
          raceDate: _now.add(const Duration(days: 16 * 7)),
          experienceLevel: 'intermediate',
          now: _now,
          durationWeeks: 16,
          runsPerWeek: 4,
        );
        for (final w in plan.weeks) {
          expect(w.qualityCountOverride, isNull, reason: goal);
          expect(w.toJson().containsKey('qualityCountOverride'), isFalse);
        }
      }
    });

    test('no taper in the VDOT guard; open-ended copy (no countdown)', () {
      expect(
        VdotAdaptationGuard.taperWeeks(
          planWeeks: 12,
          goalRace: kRunFasterGoalKey,
        ),
        0,
      );
      expect(
        planGoalKindFor(
          goalRace: kRunFasterGoalKey,
          isFirstTimeRunner: false,
          hasRaceId: false,
        ),
        PlanGoalKind.fitness,
      );
      expect(goalDisplayLabel(kRunFasterGoalKey), 'Run faster');
    });
  });

  group('materialised sessions', () {
    test(
      '4-day build weeks book Q1 tempo + Q2 intervals; cutbacks keep one',
      () {
        final plan = _plan(vdot: 45);
        for (final w in plan.weeks) {
          final q1 = w.days.where((d) => d.slot == MaterializedSlot.quality1);
          final q2 = w.days.where((d) => d.slot == MaterializedSlot.quality2);
          if (w.phase == TrainingPhase.build && !w.isCutback) {
            expect(q1.length, 1, reason: 'week ${w.weekNumber}');
            expect(q2.length, 1, reason: 'week ${w.weekNumber}');
            expect(q1.single.intent, WorkoutIntent.threshold);
            expect(q2.single.intent, WorkoutIntent.vo2max);
          } else {
            expect(q1.length + q2.length, 1, reason: 'week ${w.weekNumber}');
            expect(q1.single.intent, WorkoutIntent.threshold);
          }
          expect(
            w.days.where((d) => d.slot == MaterializedSlot.longRun).length,
            1,
          );
        }
      },
    );

    test('Q1/Q2 paces are the baseline-time paces, and scale with it', () {
      for (final minutes in [26, 21]) {
        final vdot = _vdot5k(minutes);
        final t = RunFasterTargets.forVdot(vdot);
        final week = _plan(vdot: vdot).weeks.firstWhere(
          (w) => w.phase == TrainingPhase.build && !w.isCutback,
        );
        final q1 = _mainBlock(
          week.days.firstWhere((d) => d.slot == MaterializedSlot.quality1),
        );
        final q2 = _mainBlock(
          week.days.firstWhere((d) => d.slot == MaterializedSlot.quality2),
        );
        // Threshold rungs use the tempo / cruise-interval zones, which both
        // open at Daniels T pace.
        expect(
          q1.paceMinSecondsPerKm,
          t.tempo.minSecondsPerKm,
          reason: '$minutes',
        );
        expect(q2.paceMinSecondsPerKm, t.interval.minSecondsPerKm);
        expect(q2.paceMaxSecondsPerKm, t.interval.maxSecondsPerKm);
      }
    });

    test('beginners keep the threshold-only safety rule (no VO2 work)', () {
      final plan = _plan(vdot: 34, exp: 'beginner');
      for (final w in plan.weeks) {
        for (final d in w.days) {
          expect(d.intent, isNot(WorkoutIntent.vo2max));
          expect(d.intent, isNot(WorkoutIntent.speed));
        }
      }
      // …but still two quality days in a full build week.
      final week = plan.weeks.firstWhere(
        (w) => w.phase == TrainingPhase.build && !w.isCutback,
      );
      expect(
        week.days.where(
          (d) =>
              d.slot == MaterializedSlot.quality1 ||
              d.slot == MaterializedSlot.quality2,
        ),
        hasLength(2),
      );
    });

    test('3 days: no room for two hard days plus the long run, so one', () {
      final plan = _plan(vdot: 45, days: const [1, 3, 6]);
      for (final w in plan.weeks) {
        final q = w.days.where(
          (d) =>
              d.slot == MaterializedSlot.quality1 ||
              d.slot == MaterializedSlot.quality2,
        );
        expect(q.length, lessThanOrEqualTo(1), reason: 'week ${w.weekNumber}');
      }
    });

    test(
      'a 10K racer build week on 4 days still gets one quality (untouched)',
      () {
        final skeleton = RacePlanBuilder.build(
          currentWeeklyKm: 30,
          goalRace: '10k',
          raceDate: _now.add(const Duration(days: 12 * 7)),
          experienceLevel: 'intermediate',
          now: _now,
          durationWeeks: 12,
          runsPerWeek: 4,
        );
        final plan = const PlanMaterializer().materialize(
          skeleton: skeleton,
          trainingDayIndices: const [1, 3, 4, 6],
          longRunDayIndex: 6,
          raceDistance: RaceDistance.tenK,
          experienceLevel: ExperienceLevel.intermediate,
          vdot: 45,
          inputsFingerprint: '10k-test',
        );
        for (final w in plan.weeks.where(
          (w) => w.phase == TrainingPhase.build,
        )) {
          expect(
            w.days.where((d) => d.slot == MaterializedSlot.quality2),
            isEmpty,
            reason: 'week ${w.weekNumber}',
          );
        }
      },
    );
  });
}
