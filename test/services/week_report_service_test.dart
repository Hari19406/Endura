/// The weekly report: when a week counts as earned, what the one improvement
/// line says, and the saved medals that a target change can't take away.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/services/best_efforts_service.dart';
import 'package:run_app/services/consistency_service.dart';
import 'package:run_app/services/run_reminder_service.dart';
import 'package:run_app/services/week_report_service.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Monday of the week under test; its Sunday is the 20th.
final _week = DateTime(2026, 12, 14);
final _sunday = DateTime(2026, 12, 20, 9);
final _nextMonday = DateTime(2026, 12, 21, 9);

RunRecord _run(DateTime date, [double km = 5]) => RunRecord(
  distanceKm: km,
  averagePace: '6:00',
  durationSeconds: (km * 360).round(),
  date: date,
  routePolyline: '',
  workoutType: 'easy',
);

/// A run on each of [days] (0 = Monday) of the week [weeksBack] before.
List<RunRecord> _runs(List<int> days, {int weeksBack = 0, double km = 5}) => [
  for (final d in days) _run(DateTime(2026, 12, 14 - 7 * weeksBack + d, 8), km),
];

/// Weeks of Tuesday tempo + Saturday long run, from the week before [_week].
MaterializedPlan _plan({bool tuesdayDone = false, bool saturdayDone = false}) {
  final builtAt = DateTime(2026, 12, 7);
  return MaterializedPlan(
    planId: 'p',
    builtAt: builtAt,
    builtFromVdot: 45,
    inputsFingerprint: 'fp',
    ladderState: const {},
    weeks: [
      for (var w = 0; w < 3; w++)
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
                slot: d == 1 || d == 5
                    ? MaterializedSlot.quality1
                    : MaterializedSlot.rest,
                intent: d == 1
                    ? WorkoutIntent.threshold
                    : d == 5
                    ? WorkoutIntent.endurance
                    : null,
                completion:
                    w == 1 &&
                        ((d == 1 && tuesdayDone) || (d == 5 && saturdayDone))
                    ? DayCompletion(completedAt: _week, actualKm: 5)
                    : null,
              ),
          ],
        ),
    ],
  );
}

WeekReport? _build(
  List<RunRecord> runs, {
  DateTime? now,
  int target = 3,
  MaterializedPlan? plan,
  Map<DateTime, int> earnedDays = const {},
  RunBestEffort? newBest,
}) => buildWeekReport(
  runs: runs,
  now: now ?? _sunday,
  weekMonday: _week,
  weeklyTarget: target,
  plan: plan,
  earnedDays: earnedDays,
  newBest: newBest,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Sunday reports its own week, any other day the last full one', () {
    expect(weekReportMonday(_sunday), _week);
    expect(weekReportMonday(_nextMonday), _week);
    expect(weekReportMonday(DateTime(2026, 12, 23)), _week);
    expect(isWeekReportDay(_sunday), isTrue);
    expect(isWeekReportDay(_nextMonday), isTrue);
    expect(isWeekReportDay(DateTime(2026, 12, 18)), isFalse);
  });

  test('a week with no run has no report', () {
    expect(_build(_runs([1, 3], weeksBack: 1)), isNull);
  });

  group('earned or not', () {
    test('running the target days earns it, and counts the streak', () {
      final r = _build([
        ..._runs([1, 3, 5], weeksBack: 1),
        ..._runs([1, 3, 5]),
      ])!;
      expect(r.outcome, WeekOutcome.earned);
      expect((r.ringDone, r.ringGoal), (3, 3));
      expect(r.streakWeeks, 2);
      expect(r.headline, 'You earned this week.');
      expect(r.subline, 'You ran on 3 days');
    });

    test('one day short on Sunday asks for today', () {
      final r = _build([
        ..._runs([1, 3, 5], weeksBack: 1),
        ..._runs([1, 3]),
      ])!;
      expect(r.outcome, WeekOutcome.oneLeft);
      expect((r.ringDone, r.ringGoal), (2, 3));
      expect(r.subline, 'Run today to earn your 2nd week in a row.');
    });

    test('already ran today: no more promise of one run', () {
      final r = _build(_runs([1, 6]))!;
      expect(r.outcome, WeekOutcome.other);
    });

    test('every planned run done earns it below the target', () {
      final r = _build(
        _runs([1, 5]),
        target: 4,
        plan: _plan(tuesdayDone: true, saturdayDone: true),
      )!;
      expect(r.outcome, WeekOutcome.earned);
      expect((r.ringDone, r.ringGoal), (2, 2));
      expect(r.subline, 'All 2 runs done');
    });

    test('a finished missed week after a streak is forgiven', () {
      final r = _build([
        ..._runs([1, 3, 5], weeksBack: 2),
        ..._runs([1, 3, 5], weeksBack: 1),
        ..._runs([1]),
      ], now: _nextMonday)!;
      expect(r.outcome, WeekOutcome.forgiven);
      expect(r.weekOver, isTrue);
      expect(r.streakWeeks, 2);
      expect(r.shelf.last.state, ShelfState.forgiven);
    });

    test('a saved medal outlasts a higher target', () {
      final runs = _runs([1, 3, 5]);
      expect(_build(runs, target: 5)!.earned, isFalse);
      expect(_build(runs, target: 5, earnedDays: {_week: 3})!.earned, isTrue);
      expect(
        _build(_runs([1]), target: 5, earnedDays: {_week: 3})!.earned,
        isFalse,
      );
    });
  });

  group('the improvement line', () {
    test('a new best comes first', () {
      final r = _build(
        _runs([1]),
        newBest: const RunBestEffort(
          category: DistanceCategory.k5,
          elapsedSeconds: 1634,
          rank: 1,
          totalEfforts: 4,
          bestSeconds: 1634,
        ),
      )!;
      expect(r.highlight.kind, HighlightKind.newBest);
    });

    test('then the longest run yet', () {
      final r = _build([
        ..._runs([1], weeksBack: 1),
        ..._runs([1], km: 8),
      ])!;
      expect(r.highlight.kind, HighlightKind.longestRun);
      expect(r.highlight.km, 8);
    });

    test('then the biggest week, with enough weeks to compare', () {
      final r = _build([
        for (var w = 1; w <= 3; w++) ..._runs([1], weeksBack: w, km: 9),
        ..._runs([1, 3], km: 8),
      ])!;
      expect(r.highlight.kind, HighlightKind.biggestWeek);
      expect(r.highlight.km, 16);
    });

    test('otherwise the running total, which claims nothing', () {
      final r = _build([
        ..._runs([1], weeksBack: 1, km: 9),
        ..._runs([1]),
      ])!;
      expect(r.highlight.kind, HighlightKind.total);
      expect((r.highlight.runs, r.highlight.km), (2, 14));
    });
  });

  test('the shelf never goes back before the first run', () {
    final r = _build([
      ..._runs([1, 3, 5], weeksBack: 1),
      ..._runs([1]),
    ])!;
    expect(r.shelf.map((w) => w.state), [ShelfState.won, ShelfState.open]);
  });

  test('next week comes from the plan, locked weeks only as a count', () {
    final next = _build(_runs([1]), plan: _plan())!.next!;
    expect(next.runs, 2);

    final locked = buildWeekReport(
      runs: _runs([1]),
      now: _sunday,
      weekMonday: _week,
      weeklyTarget: 3,
      plan: _plan(),
      isPro: false,
    )!.next!;
    expect(locked.km, isNull);
  });

  group('the Sunday notification', () {
    test('is worded from the week so far', () {
      final at = DateTime(2026, 12, 20, 19);
      expect(
        weekReportReminder(_build(_runs([1, 3, 5]))!, at).title,
        'You earned this week',
      );
      expect(
        weekReportReminder(_build(_runs([1, 3]))!, at).title,
        'One run left this week',
      );
      final quiet = weekReportReminder(_build(_runs([1]))!, at);
      expect(quiet.title, 'Your week is ready');
      expect(quiet.payload, kWeekReportPayload);
    });
  });

  group('saved earned weeks', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('are read back, ignoring anything unreadable', () async {
      SharedPreferences.setMockInitialValues({
        ConsistencyService.earnedWeeksKey: ['2026-12-14:3', 'junk', '1:x'],
      });
      expect(await ConsistencyService.earnedDays(), {_week: 3});
      await ConsistencyService.forgetEarnedWeeks();
      expect(await ConsistencyService.earnedDays(), isEmpty);
    });
  });
}
