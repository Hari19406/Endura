import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/archetype_envelope.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/plan/plan_materializer.dart';
import 'package:run_app/engines/planner/race_plan_builder.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/onboarding/plan_reveal_data.dart';

/// Fixed "today" so plan length is deterministic.
final _now = DateTime(2026, 1, 5); // a Monday

OnboardingAnswers _answers({
  String goal = 'half_marathon',
  int weeksOut = 16,
  double baseline = 30,
  int runsPerWeek = 4,
  List<int> selectedDays = const [0, 2, 4, 5],
  int? longRunDayIndex = 5,
  String experience = 'intermediate',
}) {
  final raceDate = _now.add(Duration(days: weeksOut * 7));
  return OnboardingAnswers(
    goal: goal,
    raceName: 'Test Half',
    raceDate: raceDate,
    experienceRaw: 'regular',
    experienceBridged: experience,
    raceGoalRaw: 'finish',
    baselineWeeklyKm: baseline,
    runsPerWeek: runsPerWeek,
    selectedDays: selectedDays,
    longRunDayIndex: longRunDayIndex,
    paceDistance: 'half',
    paceDistanceKm: 21.0975,
    currentTimeSec: 6600,
    startDate: _now,
    planWeeks: weeksOut,
    vdot: 44,
    vdotProvisional: false,
  );
}

void main() {
  group('PlanProjection', () {
    test('covers every week of the race plan', () {
      final a = _answers();
      final projection = PlanProjection.build(a, now: _now);
      final racePlan = RacePlanBuilder.build(
        currentWeeklyKm: a.baselineWeeklyKm,
        goalRace: a.goal,
        raceDate: a.raceDate,
        experienceLevel: a.experienceBridged,
        now: _now,
      );

      expect(projection.weeks.length, racePlan.weeks.length);
      expect(projection.weeks.first.week, 1);
    });

    // The single most important assertion here. WeekTarget.targetKm is the
    // un-reduced build volume; if the reveal renders that instead of
    // WeekResolver's output, cutback weeks show ~43% too much mileage and the
    // curve no longer matches the plan the athlete actually gets.
    test('cutback weeks render the reduced volume, not the raw target', () {
      final a = _answers();
      final projection = PlanProjection.build(a, now: _now);
      final racePlan = RacePlanBuilder.build(
        currentWeeklyKm: a.baselineWeeklyKm,
        goalRace: a.goal,
        raceDate: a.raceDate,
        experienceLevel: a.experienceBridged,
        now: _now,
      );

      final cutbacks = projection.weeks.where(
        (p) => p.isCutback && p.phase != TrainingPhase.taper,
      );
      expect(
        cutbacks,
        isNotEmpty,
        reason: 'expected at least one cutback week',
      );

      for (final point in cutbacks) {
        final raw = racePlan.weeks
            .firstWhere((w) => w.week == point.week)
            .targetKm;
        expect(
          point.effectiveKm,
          closeTo(raw * 0.70, 0.6),
          reason: 'week ${point.week} should be the 0.70 cutback of $raw',
        );
      }
    });

    // The reveal and free-trial graphs promise this exact plan, so every week
    // has to match what PlanMaterializer goes on to save.
    test('draws the same weekly km as the plan that gets saved', () {
      const goals = [
        '5k',
        '10k',
        'half_marathon',
        'marathon',
        'fitness',
        'run_faster',
        'intro',
      ];
      for (final goal in goals) {
        for (final weeks in const [3, 6, 8, 10, 12, 16, 18, 20]) {
          final a = _answers(goal: goal, weeksOut: weeks);
          final saved = const PlanMaterializer().materialize(
            skeleton: RacePlanBuilder.build(
              currentWeeklyKm: a.baselineWeeklyKm,
              goalRace: a.goal,
              raceDate: a.raceDate,
              experienceLevel: a.experienceBridged,
              now: _now,
              durationWeeks: a.planWeeks.clamp(3, 20),
              runsPerWeek: a.runsPerWeek,
            ),
            trainingDayIndices: a.selectedDays,
            longRunDayIndex: a.longRunDayIndex,
            raceDistance: a.raceDistance,
            experienceLevel: a.experienceLevel,
            vdot: 44,
            inputsFingerprint: 'graph-match',
            walkRun: a.isIntro,
          );
          final drawn = PlanProjection.build(a, now: _now).weeks;

          expect(drawn.length, saved.weeks.length, reason: '$goal $weeks wk');
          for (var i = 0; i < drawn.length; i++) {
            expect(
              drawn[i].effectiveKm,
              closeTo(saved.weeks[i].targetKm, 0.01),
              reason: '$goal $weeks wk, week ${i + 1}',
            );
          }
        }
      }
    });

    test('each marathon taper week drops further toward race day', () {
      final taper = PlanProjection.build(
        _answers(goal: 'marathon'),
        now: _now,
      ).weeks.where((w) => w.phase == TrainingPhase.taper).toList();

      expect(taper.length, greaterThan(1));
      for (var i = 1; i < taper.length; i++) {
        expect(taper[i].effectiveKm, lessThan(taper[i - 1].effectiveKm));
      }
    });

    test('tapers into the race', () {
      final projection = PlanProjection.build(_answers(), now: _now);
      expect(
        projection.weeks.last.effectiveKm,
        lessThan(projection.peakWeeklyKm),
      );
    });

    test('typical week is a build or peak week, never a cutback', () {
      final projection = PlanProjection.build(_answers(), now: _now);
      final point = projection.weeks.firstWhere(
        (p) => p.week == projection.typicalWeekNumber,
      );
      expect(point.isCutback, isFalse);
      expect(point.phase, anyOf(TrainingPhase.build, TrainingPhase.peak));
    });

    test('typical week honours the chosen days and long run day', () {
      final a = _answers(
        runsPerWeek: 4,
        selectedDays: const [0, 2, 4, 5],
        longRunDayIndex: 5,
      );
      final projection = PlanProjection.build(a, now: _now);

      expect(projection.typicalWeek.length, 7);

      final training = projection.typicalWeek.where((d) => !d.isRest).toList();
      expect(training.length, a.runsPerWeek);
      expect(
        training.map((d) => d.weekday).toList()..sort(),
        a.selectedDays.toList()..sort(),
      );

      final longRun = projection.typicalWeek.firstWhere((d) => d.weekday == 5);
      expect(longRun.intent, WorkoutIntent.endurance);
    });

    test('peak volume is at least the athlete baseline', () {
      final a = _answers(baseline: 30);
      final projection = PlanProjection.build(a, now: _now);
      expect(projection.peakWeeklyKm, greaterThanOrEqualTo(a.baselineWeeklyKm));
    });

    // Regression guard for the 7-day archetype fix. Before it, every session in
    // a 7-day week came back with a null distance.
    test('7 runs per week produces real distances on every day', () {
      final a = _answers(
        goal: 'marathon',
        runsPerWeek: 7,
        selectedDays: const [0, 1, 2, 3, 4, 5, 6],
        longRunDayIndex: 5,
        baseline: 60,
      );
      final projection = PlanProjection.build(a, now: _now);

      final training = projection.typicalWeek.where((d) => !d.isRest);
      expect(training.length, 7);
      for (final day in training) {
        expect(
          day.distanceKm,
          isNotNull,
          reason: 'weekday ${day.weekday} had no distance',
        );
        expect(day.distanceKm, greaterThan(0));
      }
    });

    test('a race only two weeks out still projects without throwing', () {
      final a = _answers(weeksOut: 2);
      final projection = PlanProjection.build(a, now: _now);
      expect(projection.weeks, isNotEmpty);
      expect(projection.typicalWeek.length, 7);
    });

    test('fingerprint changes when an answer changes', () {
      expect(
        _answers(runsPerWeek: 4).fingerprint,
        _answers(runsPerWeek: 4).fingerprint,
      );
      expect(
        _answers(runsPerWeek: 4).fingerprint,
        isNot(_answers(runsPerWeek: 5).fingerprint),
      );
    });
  });

  group('planEditFollowUp', () {
    PlanEditFollowUp? call({
      required PlanEditTarget edited,
      String? raceGoal = 'finish',
      int? timeToBeatSec,
      int? targetFinishSec,
      bool needsTargetTime = false,
      int? longRunDayIndex = 5,
      bool daysNeedConfirming = false,
    }) => planEditFollowUp(
      edited: edited,
      raceGoal: raceGoal,
      timeToBeatSec: timeToBeatSec,
      targetFinishSec: targetFinishSec,
      needsTargetTime: needsTargetTime,
      longRunDayIndex: longRunDayIndex,
      daysNeedConfirming: daysNeedConfirming,
    );

    test('goal edit that now needs a target time routes there', () {
      expect(
        call(
          edited: PlanEditTarget.goal,
          raceGoal: 'pr',
          needsTargetTime: true,
          timeToBeatSec: null,
        ),
        PlanEditFollowUp.targetTime,
      );
    });

    test('goal edit with the time already supplied returns to the reveal', () {
      expect(
        call(
          edited: PlanEditTarget.goal,
          raceGoal: 'pr',
          needsTargetTime: true,
          timeToBeatSec: 5400,
        ),
        isNull,
      );
    });

    test('goal edit that does not need a time returns to the reveal', () {
      expect(call(edited: PlanEditTarget.goal), isNull);
    });

    test('runs-per-week edit chains through the day picker first', () {
      expect(
        call(edited: PlanEditTarget.runsPerWeek, daysNeedConfirming: true),
        PlanEditFollowUp.trainingDays,
      );
    });

    test('day-picker edit that cleared the long run day chains on', () {
      expect(
        call(edited: PlanEditTarget.trainingDays, longRunDayIndex: null),
        PlanEditFollowUp.longRunDay,
      );
    });

    test('day-picker edit with the long run day intact returns', () {
      expect(call(edited: PlanEditTarget.trainingDays), isNull);
    });

    test('unrelated edits return straight to the reveal', () {
      expect(call(edited: PlanEditTarget.currentTime), isNull);
      expect(call(edited: PlanEditTarget.planStart), isNull);
      expect(call(edited: PlanEditTarget.longRunDay), isNull);
    });
  });

  group('first-time runner (beginner, no race) projection', () {
    // Mirrors what onboarding feeds the reveal after a "Train for your first
    // 5K" pick: beginner archetype, baseline anchored to the 5K envelope's safe
    // minimum, a synthetic race date from start + plan length.
    OnboardingAnswers firstTimer5k() {
      final planWeeks = 10;
      return OnboardingAnswers(
        goal: '5k',
        raceDate: _now.add(Duration(days: planWeeks * 7)),
        experienceRaw: 'just_starting',
        experienceBridged: 'beginner',
        raceGoalRaw: 'finish',
        baselineWeeklyKm: RaceArchetypeEnvelope.fiveK.baselineKm.min,
        runsPerWeek: 3,
        selectedDays: const [1, 3, 5],
        longRunDayIndex: 5,
        paceDistance: '5k',
        paceDistanceKm: 5.0,
        currentTimeSec: 0,
        startDate: _now,
        planWeeks: planWeeks,
        vdot: 40,
        vdotProvisional: true,
      );
    }

    test('builds a full projection without throwing', () {
      final p = PlanProjection.build(firstTimer5k(), now: _now);
      expect(p.weeks, isNotEmpty);
      expect(p.weeks.first.week, 1);
    });

    test(
      'no VO2 max / speed / hard-interval sessions anywhere in the plan',
      () {
        final p = PlanProjection.build(firstTimer5k(), now: _now);
        final slots = [...p.typicalWeek, ...p.previewWeek];
        expect(slots, isNotEmpty);
        for (final s in slots) {
          expect(
            s.intent,
            isNot(anyOf(WorkoutIntent.vo2max, WorkoutIntent.speed)),
            reason: 'first-timer weeks must stay aerobic / threshold only',
          );
        }
        // Beginner keeps at most one quality touch per week.
        expect(p.maxQuality, lessThanOrEqualTo(1));
      },
    );

    test('baseline sits at the envelope safe minimum', () {
      final p = PlanProjection.build(firstTimer5k(), now: _now);
      expect(
        p.minWeeklyKm,
        lessThanOrEqualTo(RaceArchetypeEnvelope.fiveK.baselineKm.min + 1),
      );
    });
  });
}
