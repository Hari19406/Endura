/// Rule-driven workout selection (threshold / VO₂max / race-specific).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/archetype_table.dart' show ExperienceLevel;
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/engines/plan/plan_materializer.dart';
import 'package:run_app/engines/plan/workout_rules.dart';
import 'package:run_app/engines/planner/race_plan_builder.dart';
import 'package:run_app/models/race_plan.dart';
import 'package:run_app/models/training_phase.dart';

const _goal = {
  RaceDistance.fiveK: '5k',
  RaceDistance.tenK: '10k',
  RaceDistance.halfMarathon: 'half_marathon',
  RaceDistance.marathon: 'marathon',
};

MaterializedPlan _plan(
  RaceDistance race,
  ExperienceLevel level, {
  int weeks = 16,
  int days = 5,
  double km = 40,
}) {
  final now = DateTime(2026, 3, 2);
  final skeleton = RacePlanBuilder.build(
    currentWeeklyKm: km,
    goalRace: _goal[race]!,
    raceDate: now.add(Duration(days: weeks * 7)),
    experienceLevel: level.name,
    now: now,
    runsPerWeek: days,
  );
  return const PlanMaterializer().materialize(
    skeleton: skeleton,
    trainingDayIndices: const {
      4: [0, 2, 4, 6],
      5: [0, 2, 3, 5, 6],
    }[days]!,
    longRunDayIndex: 6,
    raceDistance: race,
    experienceLevel: level,
    vdot: 45,
    inputsFingerprint: 'fp',
  );
}

/// Template ids of [intent] days by week, in plan order.
List<List<String>> _byWeek(MaterializedPlan p, WorkoutIntent intent) => [
  for (final w in p.weeks)
    [
      for (final d in w.days)
        if (d.intent == intent && d.templateId != null) d.templateId!,
    ],
];

void main() {
  group('rule table', () {
    test('every listed workout is valid for its race and phase', () {
      for (final intent in WorkoutRules.ruleDrivenIntents) {
        for (final race in RaceDistance.values) {
          for (final phase in TrainingPhase.values) {
            for (final level in ExperienceLevel.values) {
              final valid = WorkoutLibrary.forSlot(
                intent: intent,
                raceDistance: race,
                phase: phase,
              ).map((t) => t.id).toSet();
              final rungs = WorkoutRules.rungsFor(
                intent: intent,
                race: race,
                phase: phase,
                experience: level,
              );
              for (final id in rungs) {
                expect(
                  valid,
                  contains(id),
                  reason: '$id is not valid for ${intent.name} / ${race.name} '
                      '/ ${phase.name}',
                );
              }
              expect(rungs.toSet().length, rungs.length, reason: 'dupes');
            }
          }
        }
      }
    });

    test('threshold has a rule for every phase a plan runs in', () {
      for (final race in RaceDistance.values) {
        for (final level in ExperienceLevel.values) {
          for (final phase in const [
            TrainingPhase.base,
            TrainingPhase.build,
            TrainingPhase.peak,
            TrainingPhase.taper,
          ]) {
            expect(
              WorkoutRules.rungsFor(
                intent: WorkoutIntent.threshold,
                race: race,
                phase: phase,
                experience: level,
              ),
              isNotEmpty,
              reason: '${race.name}/${phase.name}/${level.name}',
            );
          }
        }
      }
    });
  });

  group('position inside a phase', () {
    test('spreads a short phase across the list, never exceeding 3 weeks', () {
      // 2-week phase, 4 entries: one week each on the first two.
      int at(int w, int weeks, int n) => WorkoutRules.rungIndex(
        weekIndex: w,
        phaseWeeks: weeks,
        rungCount: n,
      );
      expect([at(0, 2, 4), at(1, 2, 4)], [0, 1]);
      // Long phase: 3 weeks per entry.
      expect([for (var w = 0; w < 7; w++) at(w, 12, 3)], [0, 0, 0, 1, 1, 1, 2]);
      // Never past the end.
      expect(at(20, 4, 3), 2);
    });

    test('phasePosition skips cutback weeks and repeats on a cutback', () {
      final weeks = [
        for (var w = 1; w <= 8; w++)
          WeekTarget(
            week: w,
            targetKm: 30,
            phase: w <= 5 ? TrainingPhase.base : TrainingPhase.build,
            qualityCount: 1,
            hasLongRun: true,
            longRunKm: 10,
            keySession: 'easy',
          ),
      ];
      // Base = weeks 1-5; week 4 is a cutback → 4 non-cutback weeks (1,2,3,5).
      ({int index, int count}) pos(int w) =>
          WorkoutRules.phasePosition(weeks: weeks, weekNumber: w);
      expect(pos(1), (index: 0, count: 4));
      expect(pos(3), (index: 2, count: 4));
      expect(pos(4), (index: 2, count: 4)); // cutback repeats week 3
      expect(pos(5), (index: 3, count: 4));
      expect(pos(6).index, 0); // build restarts
    });
  });

  group('plans', () {
    test('a marathon plan no longer repeats one workout for the whole plan', () {
      final p = _plan(
        RaceDistance.marathon,
        ExperienceLevel.advanced,
        weeks: 18,
        days: 5,
        km: 60,
      );
      final ids = {for (final w in _byWeek(p, WorkoutIntent.threshold)) ...w};
      expect(ids.length, greaterThanOrEqualTo(4), reason: '$ids');
    });

    test('Q1 and Q2 of the same intent in one week are never the same workout',
        () {
      for (final race in RaceDistance.values) {
        final p = _plan(race, ExperienceLevel.advanced, days: 5, km: 60);
        for (final w in p.weeks) {
          for (final intent in WorkoutRules.ruleDrivenIntents) {
            final ids = [
              for (final d in w.days)
                if (d.intent == intent && d.templateId != null) d.templateId!,
            ];
            expect(
              ids.toSet().length,
              ids.length,
              reason: '${race.name} W${w.weekNumber} $intent $ids',
            );
          }
        }
      }
    });

    test('different races get different threshold workouts', () {
      List<String> seq(RaceDistance r) => [
        for (final w in _byWeek(
          _plan(r, ExperienceLevel.intermediate),
          WorkoutIntent.threshold,
        ))
          ...w,
      ];
      expect(seq(RaceDistance.tenK), isNot(seq(RaceDistance.marathon)));
      expect(seq(RaceDistance.halfMarathon), contains('steady_state'));
      expect(seq(RaceDistance.fiveK), isNot(contains('steady_state')));
    });

    test('beginners start threshold work with fartlek, then move on', () {
      final p = _plan(RaceDistance.tenK, ExperienceLevel.beginner, days: 4);
      final base = [
        for (final w in p.weeks.where((w) => w.phase == TrainingPhase.base))
          ...[
            for (final d in w.days)
              if (d.intent == WorkoutIntent.threshold && d.templateId != null)
                d.templateId!,
          ],
      ];
      expect(base.first, 'fartlek_classic');
      expect(base.toSet().length, greaterThan(1));
    });

    test('float threshold is reachable in 10K, half and marathon peaks', () {
      for (final race in const [
        RaceDistance.tenK,
        RaceDistance.halfMarathon,
        RaceDistance.marathon,
      ]) {
        final p = _plan(
          race,
          ExperienceLevel.advanced,
          weeks: race == RaceDistance.marathon ? 18 : 14,
          days: 5,
          km: 60,
        );
        final all = {
          for (final w in p.weeks)
            for (final d in w.days)
              if (d.templateId != null) d.templateId!,
        };
        expect(all, contains('threshold_float'), reason: race.name);
      }
    });

    test('building the same plan twice is identical (no hidden state)', () {
      List<String> flat(MaterializedPlan p) => [
        for (final w in p.weeks)
          for (final d in w.days) '${w.weekNumber}:${d.templateId}',
      ];
      final a = _plan(RaceDistance.tenK, ExperienceLevel.intermediate);
      final b = _plan(RaceDistance.tenK, ExperienceLevel.intermediate);
      expect(flat(a), flat(b));
    });
  });
}
