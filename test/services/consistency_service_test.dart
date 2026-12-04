/// ConsistencyService.fromRunDates: weekly streaks (weeks in a row hitting
/// the runs-per-week target), counted in unique run days.
library;

import 'package:flutter_test/flutter_test.dart';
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

void main() {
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

  test('a missed week ends the current streak but keeps the best', () {
    final s = _compute([
      ..._week(4, _full),
      ..._week(3, _full),
      ..._week(2, _full),
      ..._week(1, [0, 3, 6]),
      ..._week(0, [0]),
    ]);
    expect(s.currentStreak, 0);
    expect(s.longestStreak, 3);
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
    expect(_monday(7), DateTime(2026, 9, 14));
    expect(s.currentStreak, 0);
    expect(s.longestStreak, 5);
  });
}
