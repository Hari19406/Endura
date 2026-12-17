/// ConsistencyService.fromRunDates: weekly streaks (weeks in a row hitting
/// the runs-per-week target), counted in unique run days.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/services/consistency_service.dart';

final _now = DateTime(2026, 11, 4, 12); // Wednesday

/// Monday of the week [back] weeks before this one.
DateTime _monday(int back) => DateTime(2026, 11, 2 - 7 * back);

/// Runs at 7 AM on the given weekday offsets (0 = Mon) of that week.
List<DateTime> _week(int back, List<int> days) => [
  for (final d in days)
    DateTime(_monday(back).year, _monday(back).month, _monday(back).day + d, 7),
];

const _full = [0, 1, 3, 6];

ConsistencyData _compute(List<DateTime> dates, {int target = 4}) =>
    ConsistencyService.fromRunDates(dates, now: _now, weeklyTarget: target);

/// A plan whose week 1 starts 2 weeks before [_now]; each week plans Monday
/// and Thursday, and [done] says how many of the two were run.
MaterializedPlan _plan(List<int> done) => MaterializedPlan(
  planId: 'p',
  builtAt: _monday(done.length - 1),
  builtFromVdot: 45,
  inputsFingerprint: 'fp',
  ladderState: const {},
  weeks: [
    for (var w = 0; w < done.length; w++)
      MaterializedWeek(
        weekNumber: w + 1,
        phase: TrainingPhase.build,
        targetKm: 20,
        isCutback: false,
        isFrozen: false,
        days: [
          for (var d = 0; d < 7; d++)
            MaterializedDay(
              weekday: d,
              slot: d == 0 || d == 3
                  ? MaterializedSlot.quality1
                  : MaterializedSlot.rest,
              completion: (d == 0 && done[w] > 0) || (d == 3 && done[w] > 1)
                  ? DayCompletion(completedAt: _monday(0), actualKm: 5)
                  : null,
            ),
        ],
      ),
  ],
);

void main() {
  test('a week with every planned run done counts below the usual target', () {
    final weeks = ConsistencyService.completedPlanWeeks(
      _plan([2, 2, 2]),
      now: _now,
    );
    final s = ConsistencyService.fromRunDates(
      [
        ..._week(2, [0, 3]),
        ..._week(1, [0, 3]),
        ..._week(0, [0, 3]),
      ],
      now: _now,
      weeklyTarget: 4,
      completedPlanWeeks: weeks,
    );
    expect(s.currentStreak, 3);
    expect(s.longestStreak, 3);
    expect(s.targetHitThisWeek, isTrue);
  });

  test('a plan week with a run still missing does not count', () {
    final weeks = ConsistencyService.completedPlanWeeks(
      _plan([2, 1, 1]),
      now: _now,
    );
    expect(weeks, {_monday(2)});
  });

  test('no runs → no streak', () {
    final s = _compute(const []);
    expect(s.currentStreak, 0);
    expect(s.longestStreak, 0);
    expect(s.runsThisWeek, 0);
    expect(s.weeklyTarget, 4);
  });

  test('an unfinished current week does not break the streak', () {
    final s = _compute([
      ..._week(3, _full),
      ..._week(2, _full),
      ..._week(1, _full),
      ..._week(0, [0, 1]),
    ]);
    expect(s.currentStreak, 3);
    expect(s.longestStreak, 3);
    expect(s.runsThisWeek, 2);
    expect(s.targetHitThisWeek, isFalse);
  });

  test('the current week counts once its target is hit', () {
    final dates = [
      ..._week(2, _full),
      ..._week(1, _full),
      ..._week(0, [0, 1, 2]),
      DateTime(2026, 11, 4, 6), // a second run on Wednesday
    ];
    final notYet = _compute(dates);
    expect(notYet.runsThisWeek, 3); // Wednesday counted once
    expect(notYet.targetHitThisWeek, isFalse);
    expect(notYet.currentStreak, 2);

    final hit = _compute(dates, target: 3);
    expect(hit.targetHitThisWeek, isTrue);
    expect(hit.currentStreak, 3);
  });

  test('one missed week is forgiven: it keeps the streak, adds nothing', () {
    final dates = [
      ..._week(4, _full),
      ..._week(3, _full),
      ..._week(2, _full),
      ..._week(1, [0, 3, 6]),
    ];
    final s = _compute(dates);
    expect(s.currentStreak, 3);
    expect(s.longestStreak, 3);
    expect(s.lastWeekForgiven, isTrue);

    final next = _compute([...dates, ..._week(0, _full)]);
    expect(next.currentStreak, 4);
    expect(next.lastWeekForgiven, isTrue);
  });

  test('a second missed week in four ends the streak, best is kept', () {
    final s = _compute([
      ..._week(5, _full),
      ..._week(4, _full),
      ..._week(3, _full),
      // Week 2 missed (forgiven), week 1 missed again (not).
      ..._week(0, [0]),
    ]);
    expect(s.currentStreak, 0);
    expect(s.longestStreak, 3);
    expect(s.lastWeekForgiven, isFalse);
  });

  test('forgiven again only once three weeks have passed', () {
    // Oldest first: good, missed, good, good, good, missed.
    final ok = _compute([
      for (final w in [6, 4, 3, 2]) ..._week(w, _full),
    ]);
    expect(ok.currentStreak, 4);
    expect(ok.lastWeekForgiven, isTrue);

    // Good, missed, good, good, missed: one week too soon.
    final soon = _compute([
      for (final w in [5, 3, 2]) ..._week(w, _full),
    ]);
    expect(soon.currentStreak, 0);
    expect(soon.longestStreak, 3);
  });

  test('two runs on one day count as one run day', () {
    final s = _compute([
      ..._week(1, [0, 3, 6]),
      DateTime(2026, 10, 26, 18), // second run on Monday
    ]);
    expect(s.currentStreak, 0);
    expect(s.longestStreak, 0);
  });

  test('best streak across a month boundary (Sep → Oct)', () {
    // Weeks of 14 Sep … 12 Oct: their keys ("2026-9-28", "2026-10-5") sort
    // out of order as strings.
    final s = _compute([for (var w = 7; w >= 3; w--) ..._week(w, _full)]);
    // Two missed weeks since (only the first is forgiven).
    expect(_monday(7), DateTime(2026, 9, 14));
    expect(s.currentStreak, 0);
    expect(s.longestStreak, 5);
  });
}
