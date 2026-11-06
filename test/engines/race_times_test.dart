/// Race times at more than one distance: which fitness number each pace comes
/// from, how the gap between two times reads, and that the split survives
/// storage, re-pricing and weekly vDOT nudges.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/core/pace_table.dart';
import 'package:run_app/engines/core/race_times.dart';
import 'package:run_app/engines/core/vdot_calculator.dart';
import 'package:run_app/engines/memory/engine_memory.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/engines/plan/plan_adaptation.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/utils/pace_analytics.dart';

RaceTimeEntry _t(
  String distance,
  int seconds, {
  bool excluded = false,
  bool confirmed = false,
}) => RaceTimeEntry(
  distance: distance,
  seconds: seconds,
  excluded: excluded,
  confirmed: confirmed,
);

const _fiveK = 20 * 60 + 38;
const _tenK = 47 * 60;

MaterializedDay _day(int weekday, int pace, {bool done = false}) =>
    MaterializedDay(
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
      completion: done
          ? DayCompletion(completedAt: DateTime(2026, 1, 5), actualKm: 5)
          : null,
    );

int _pace(MaterializedPlan p, int week, int weekday) => p
    .weekByNumber(week)!
    .days
    .firstWhere((d) => d.weekday == weekday)
    .workout!
    .blocks
    .first
    .paceMinSecondsPerKm;

void main() {
  group('paceSplitFrom', () {
    test('no times gives nothing', () {
      expect(paceSplitFrom(const []), isNull);
    });

    test('one time sets every pace, same as before', () {
      final split = paceSplitFrom([_t('5k', _fiveK)])!;
      final vdot = vdotFromPr(
        prTimeSeconds: _fiveK,
        prDistanceKm: 5,
        confidence: PrConfidence.high,
      );
      expect(split, PaceSplit.uniform(vdot));
      expect(split.tempoOffset, 0);
      expect(split.speedOffset, 0);
    });

    test('5K and 10K: intervals from the 5K, the rest from the 10K', () {
      final split = paceSplitFrom([_t('5k', _fiveK), _t('10k', _tenK)])!;
      expect(split.speed, _t('5k', _fiveK).vdot);
      expect(split.endurance, _t('10k', _tenK).vdot);
      expect(split.tempo, _t('10k', _tenK).vdot);
      expect(split.speed, greaterThan(split.endurance));
    });

    test('order of entry does not matter', () {
      expect(
        paceSplitFrom([_t('10k', _tenK), _t('5k', _fiveK)]),
        paceSplitFrom([_t('5k', _fiveK), _t('10k', _tenK)]),
      );
    });

    test('a half or marathon also sets easy and long runs', () {
      final half = paceSplitFrom([_t('5k', _fiveK), _t('half', 7200)])!;
      expect(half.endurance, _t('half', 7200).vdot);
      final full = paceSplitFrom([_t('5k', _fiveK), _t('marathon', 15000)])!;
      expect(full.endurance, _t('marathon', 15000).vdot);
    });

    test('tempo comes from whichever race is nearest one hour', () {
      final split = paceSplitFrom([
        _t('5k', _fiveK),
        _t('10k', 2820), // 47 min: 13 off an hour
        _t('half', 6600), // 1:50: 50 off an hour
      ])!;
      expect(split.tempo, _t('10k', 2820).vdot);
    });

    test('tempo sits between a 5K and a marathon', () {
      final split = paceSplitFrom([_t('5k', _fiveK), _t('marathon', 13500)])!;
      expect(split.tempo, greaterThan(split.endurance));
      expect(split.tempo, lessThan(split.speed));
    });

    test('a ruled-out time sets no paces', () {
      final split = paceSplitFrom([
        _t('5k', _fiveK),
        _t('10k', _tenK, excluded: true),
      ])!;
      expect(split, PaceSplit.uniform(_t('5k', _fiveK).vdot));
    });

    test('an endurance-strong runner keeps intervals faster than tempo', () {
      // A slow 5K beside a fast half: taken literally, tempo beats intervals.
      final split = paceSplitFrom([_t('5k', 30 * 60), _t('half', 90 * 60)])!;
      expect(split.speed, greaterThanOrEqualTo(split.tempo - 3));
      expect(split.tempo, greaterThanOrEqualTo(split.endurance - 3));
    });

    test('at the largest allowed deficit the zones stay in order', () {
      for (var v = 33; v <= 85; v++) {
        final table = PaceTable(v, tempoOffset: -3, speedOffset: -3);
        final marathon = table.resolve(PaceZone.marathonPace);
        final tempo = table.resolve(PaceZone.tempo);
        expect(
          tempo.targetPace,
          lessThan(marathon.targetPace),
          reason: 'vDOT $v: tempo slower than marathon pace',
        );
        final equal = PaceTable(v, tempoOffset: 0, speedOffset: -3);
        expect(
          equal.resolve(PaceZone.vo2Intervals).targetPace,
          lessThan(equal.resolve(PaceZone.tempo).targetPace),
          reason: 'vDOT $v: intervals slower than tempo',
        );
      }
    });
  });

  group('widestRaceTimeGap', () {
    test('needs two times', () {
      expect(widestRaceTimeGap([_t('5k', _fiveK)]), isNull);
    });

    test('20:38 5K predicts about a 42:50 10K, and 47:00 is the normal note', () {
      final gap = widestRaceTimeGap([_t('5k', _fiveK), _t('10k', _tenK)])!;
      expect(gap.predictedLongerSeconds, closeTo(42 * 60 + 50, 30));
      expect(gap.longerIsSlower, isTrue);
      expect(gap.isAligned, isFalse);
      expect(gap.isBig, isFalse);
      expect(gap.needsCheck, isFalse);
      expect(gap.percent, inInclusiveRange(9, 10));
    });

    test('times that agree line up', () {
      final predicted = widestRaceTimeGap([
        _t('5k', _fiveK),
        _t('10k', _tenK),
      ])!.predictedLongerSeconds;
      final gap = widestRaceTimeGap([
        _t('5k', _fiveK),
        _t('10k', predicted + 5),
      ])!;
      expect(gap.isAligned, isTrue);
    });

    test('a very slow longer race asks, and blames the longer race', () {
      final gap = widestRaceTimeGap([
        _t('5k', _fiveK),
        _t('10k', 49 * 60 + 30),
      ])!;
      expect(gap.isBig, isTrue);
      expect(gap.needsCheck, isTrue);
      expect(gap.weaker.distance, '10k');
      expect(gap.percent, inInclusiveRange(15, 16));
    });

    test('a very fast longer race blames the shorter race', () {
      final gap = widestRaceTimeGap([_t('5k', 30 * 60), _t('10k', 45 * 60)])!;
      expect(gap.longerIsSlower, isFalse);
      expect(gap.isBig, isTrue);
      expect(gap.weaker.distance, '5k');
    });

    test('once confirmed it stops asking', () {
      final gap = widestRaceTimeGap([
        _t('5k', _fiveK),
        _t('10k', 49 * 60 + 30, confirmed: true),
      ])!;
      expect(gap.isBig, isTrue);
      expect(gap.needsCheck, isFalse);
    });

    test('a ruled-out time leaves no gap', () {
      expect(
        widestRaceTimeGap([
          _t('5k', _fiveK),
          _t('10k', 49 * 60 + 30, excluded: true),
        ]),
        isNull,
      );
    });
  });

  group('vdotNearestDistance', () {
    test('judges a goal against the nearest time', () {
      final times = [_t('5k', _fiveK), _t('marathon', 15000)];
      expect(vdotNearestDistance(times, '5k'), _t('5k', _fiveK).vdot);
      expect(vdotNearestDistance(times, '10k'), _t('5k', _fiveK).vdot);
      expect(
        vdotNearestDistance(times, 'half_marathon'),
        _t('marathon', 15000).vdot,
      );
    });
  });

  group('PaceTable offsets', () {
    test('no offsets is the old table', () {
      for (final zone in [
        PaceZone.aerobicEasy,
        PaceZone.tempo,
        PaceZone.vo2Intervals,
        PaceZone.strides,
      ]) {
        final plain = const PaceTable(45).resolve(zone);
        final zero = const PaceTable(
          45,
          tempoOffset: 0,
          speedOffset: 0,
        ).resolve(zone);
        expect(zero.minSecondsPerKm, plain.minSecondsPerKm);
        expect(zero.maxSecondsPerKm, plain.maxSecondsPerKm);
      }
    });

    test('each band follows its own number', () {
      const table = PaceTable(43, tempoOffset: 2, speedOffset: 5);
      expect(
        table.resolve(PaceZone.aerobicEasy).minSecondsPerKm,
        pacesFor(43).ePaceSecPerKm.$1,
      );
      expect(
        table.resolve(PaceZone.marathonPace).minSecondsPerKm,
        pacesFor(43).mPaceSecPerKm.$1,
      );
      expect(
        table.resolve(PaceZone.tempo).minSecondsPerKm,
        pacesFor(45).tPaceSecPerKm.$1,
      );
      expect(
        table.resolve(PaceZone.vo2Intervals).minSecondsPerKm,
        pacesFor(48).iPaceSecPerKm.$1,
      );
      expect(
        table.resolve(PaceZone.strides).minSecondsPerKm,
        pacesFor(48).rPaceSecPerKm.$1,
      );
    });

    test('offsets past the table clamp instead of throwing', () {
      const table = PaceTable(84, speedOffset: 5);
      expect(
        table.resolve(PaceZone.vo2Intervals).minSecondsPerKm,
        pacesFor(85).iPaceSecPerKm.$1,
      );
    });
  });

  group('PaceZoneConfig offsets', () {
    test('zones stay in order with a speed-strong split', () {
      final c = PaceZoneConfig.fromVdot(43, speedOffset: 5);
      final cuts = c.cutoffsSecPerKm;
      for (var i = 1; i < cuts.length; i++) {
        expect(cuts[i], lessThan(cuts[i - 1]));
      }
      // Easy zone edge is the endurance number's, interval edge the speed one's.
      expect(cuts.first, PaceZoneConfig.fromVdot(43).cutoffsSecPerKm.first);
      expect(cuts.last, PaceZoneConfig.fromVdot(48).cutoffsSecPerKm.last);
    });
  });

  group('storage', () {
    test('an entry round-trips, and a bad row is dropped', () {
      final entry = RaceTimeEntry(
        distance: '10k',
        seconds: _tenK,
        recordedAt: DateTime(2026, 10, 2),
        excluded: true,
        confirmed: true,
      );
      final back = RaceTimeEntry.fromJson(entry.toJson())!;
      expect(back, entry);
      expect(back.recordedAt, entry.recordedAt);
      expect(RaceTimeEntry.fromJson({'distance': '10k'}), isNull);
      expect(
        RaceTimeEntry.fromJson({'distance': '7k', 'seconds': 100}),
        isNull,
      );
      expect(RaceTimeEntry.fromJson('nope'), isNull);
    });

    test('engine memory keeps times and offsets', () {
      final memory = EngineMemory(
        vdotScore: 43,
        tempoVdotOffset: 1,
        speedVdotOffset: 5,
        raceTimes: [_t('5k', _fiveK), _t('10k', _tenK)],
      );
      final back = EngineMemory.fromJson(memory.toJson());
      expect(back.tempoVdotOffset, 1);
      expect(back.speedVdotOffset, 5);
      expect(back.raceTimes, memory.raceTimes);
    });

    test('memory saved before this feature reads as one number', () {
      final json = const EngineMemory(vdotScore: 43).toJson()
        ..remove('tempoVdotOffset')
        ..remove('speedVdotOffset')
        ..remove('raceTimes');
      final back = EngineMemory.fromJson(json);
      expect(back.tempoVdotOffset, 0);
      expect(back.speedVdotOffset, 0);
      expect(back.raceTimes, isEmpty);
    });

    test('a plan keeps the offsets its paces were baked from', () {
      final plan = MaterializedPlan(
        planId: 'p',
        builtAt: DateTime(2026, 1, 5),
        builtFromVdot: 43,
        tempoVdotOffset: 1,
        speedVdotOffset: 5,
        inputsFingerprint: 'fp',
        weeks: const [],
      );
      final back = MaterializedPlan.fromJson(plan.toJson());
      expect(back.tempoVdotOffset, 1);
      expect(back.speedVdotOffset, 5);
    });
  });

  group('recalibratePaces with separate numbers', () {
    final easy = pacesFor(48).ePaceSecPerKm.$1;
    final tempo = pacesFor(48).tPaceSecPerKm.$1;
    final interval = pacesFor(48).iPaceSecPerKm.$1;

    MaterializedPlan plan() => MaterializedPlan(
      planId: 'p',
      builtAt: DateTime(2026, 1, 5),
      builtFromVdot: 48,
      inputsFingerprint: 'fp',
      weeks: [
        for (var n = 1; n <= 3; n++)
          MaterializedWeek(
            weekNumber: n,
            phase: TrainingPhase.build,
            targetKm: 40,
            isCutback: false,
            isFrozen: false,
            days: [_day(0, easy), _day(2, tempo), _day(4, interval)],
          ),
      ],
    );

    // Tuesday of week 2.
    final asOf = DateTime(2026, 1, 13);

    test('a new 10K moves easy and tempo, and leaves intervals alone', () {
      final result = PlanAdaptation.recalibratePaces(
        plan: plan(),
        newVdot: 43,
        tempoVdotOffset: 0,
        speedVdotOffset: 5,
        asOfDate: asOf,
      );
      final p = result.plan;
      expect(result.changed, isTrue);
      expect(p.builtFromVdot, 43);
      expect(p.tempoVdotOffset, 0);
      expect(p.speedVdotOffset, 5);

      // Week 3: everything upcoming follows its own number.
      expect(_pace(p, 3, 4), interval);
      expect(_pace(p, 3, 2), closeTo(pacesFor(43).tPaceSecPerKm.$1, 3));
      expect(_pace(p, 3, 0), closeTo(pacesFor(43).ePaceSecPerKm.$1, 3));
      expect(_pace(p, 3, 0), greaterThan(easy));

      // Week 2: Monday has gone; later days follow.
      expect(_pace(p, 2, 0), easy);
      expect(_pace(p, 2, 2), greaterThan(tempo));
    });

    test('a weekly nudge keeps the gap between the numbers', () {
      final split = plan().copyWith(
        builtFromVdot: 43,
        tempoVdotOffset: 0,
        speedVdotOffset: 5,
      );
      final result = PlanAdaptation.recalibratePaces(
        plan: split,
        newVdot: 44,
        asOfDate: asOf,
      );
      expect(result.plan.builtFromVdot, 44);
      expect(result.plan.speedVdotOffset, 5);
      expect(result.plan.tempoVdotOffset, 0);
    });

    test('firstPaceChange finds the next workout that moved', () {
      final p = plan();
      final result = PlanAdaptation.recalibratePaces(
        plan: p,
        newVdot: 43,
        tempoVdotOffset: 0,
        speedVdotOffset: 5,
        asOfDate: asOf,
      );
      // Tuesday of week 2: Wednesday's tempo is the next day that can change.
      expect(
        PlanAdaptation.firstPaceChange(p, result.plan),
        DateTime(2026, 1, 14),
      );
      expect(PlanAdaptation.firstPaceChange(p, p), isNull);
    });

    test('firstPaceChange skips workouts a new short time leaves alone', () {
      final p = MaterializedPlan(
        planId: 'p',
        builtAt: DateTime(2026, 1, 5),
        builtFromVdot: 43,
        inputsFingerprint: 'fp',
        weeks: [
          for (var n = 1; n <= 2; n++)
            MaterializedWeek(
              weekNumber: n,
              phase: TrainingPhase.build,
              targetKm: 40,
              isCutback: false,
              isFrozen: false,
              days: [
                _day(2, pacesFor(43).tPaceSecPerKm.$1),
                _day(4, pacesFor(43).iPaceSecPerKm.$1),
              ],
            ),
        ],
      );
      final result = PlanAdaptation.recalibratePaces(
        plan: p,
        newVdot: 43,
        speedVdotOffset: 5,
        asOfDate: DateTime(2026, 1, 12), // Monday of week 2
      );
      // Wednesday's tempo stays on the 10K; Friday's intervals are first.
      expect(
        PlanAdaptation.firstPaceChange(p, result.plan),
        DateTime(2026, 1, 16),
      );
    });

    test('nothing changes when no number does', () {
      final p = plan();
      final result = PlanAdaptation.recalibratePaces(
        plan: p,
        newVdot: 48,
        asOfDate: asOf,
      );
      expect(result.changed, isFalse);
      expect(identical(result.plan, p), isTrue);
    });
  });

  test('formatRaceTime', () {
    expect(formatRaceTime(_fiveK), '20:38');
    expect(formatRaceTime(_tenK), '47:00');
    expect(formatRaceTime(3 * 3600 + 5 * 60 + 9), '3:05:09');
  });
}
