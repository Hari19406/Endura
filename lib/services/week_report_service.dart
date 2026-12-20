// lib/services/week_report_service.dart
//
// The numbers and words behind the weekly "earned week" screen, Home's Sunday
// card and the Sunday notification. A week is earned by the same rule as the
// streak (ConsistencyService), so the three can never disagree.

import 'package:flutter/foundation.dart';

import '../engines/config/workout_template_library.dart' show WorkoutIntent;
import '../engines/memory/engine_memory_service.dart';
import '../engines/plan/materialized_plan.dart';
import '../engines/plan/plan_store.dart';
import '../screens/calendar_day_status.dart';
import '../screens/run_celebration_screen.dart' show pickNewBest;
import '../utils/database_service.dart';
import '../utils/plan_access.dart';
import '../utils/plan_calendar.dart';
import 'best_efforts_service.dart';
import 'consistency_service.dart';
import 'revenue_cat_service.dart';

/// The week the report is about: the one ending today on a Sunday, otherwise
/// the last finished one.
DateTime weekReportMonday(DateTime now) {
  final back = now.weekday == DateTime.sunday ? 6 : now.weekday + 6;
  return DateTime(now.year, now.month, now.day - back);
}

/// Home shows the report card on Sunday and Monday.
bool isWeekReportDay(DateTime now) =>
    now.weekday == DateTime.sunday || now.weekday == DateTime.monday;

enum WeekOutcome { earned, oneLeft, forgiven, other }

enum ShelfState { won, forgiven, open, missed }

@immutable
class ShelfWeek {
  final DateTime monday;
  final ShelfState state;

  const ShelfWeek(this.monday, this.state);
}

enum HighlightKind { newBest, longestRun, biggestWeek, total }

/// The "you're getting better" line. [total] is the fallback when nothing
/// stands out, and is not a claim of improvement.
@immutable
class WeekHighlight {
  final HighlightKind kind;
  final DistanceCategory? category;
  final int? seconds;
  final double km;
  final int runs;

  const WeekHighlight(
    this.kind, {
    this.category,
    this.seconds,
    this.km = 0,
    this.runs = 0,
  });
}

@immutable
class NextWeek {
  final int runs;

  /// Null on locked plan weeks, where only the number of runs shows.
  final double? km;
  final double? longKm;

  const NextWeek({required this.runs, this.km, this.longKm});
}

@immutable
class WeekReport {
  final DateTime weekMonday;

  /// The week has ended, so nothing more can change it.
  final bool weekOver;
  final WeekOutcome outcome;

  /// The medal ring: filled pieces out of all of them.
  final int ringDone;
  final int ringGoal;

  /// Every planned run was done.
  final bool planComplete;

  /// The one run left has to be today's planned one.
  final bool needsPlannedRun;

  /// Good weeks in a row, counting this one only if earned.
  final int streakWeeks;
  final int runDays;
  final int weeklyTarget;
  final int runCount;
  final double distanceKm;
  final int movingSeconds;
  final WeekHighlight highlight;
  final List<ShelfWeek> shelf;
  final NextWeek? next;

  const WeekReport({
    required this.weekMonday,
    required this.weekOver,
    required this.outcome,
    required this.ringDone,
    required this.ringGoal,
    required this.streakWeeks,
    required this.runDays,
    required this.weeklyTarget,
    required this.runCount,
    required this.distanceKm,
    required this.movingSeconds,
    required this.highlight,
    required this.shelf,
    this.planComplete = false,
    this.needsPlannedRun = false,
    this.next,
  });

  bool get earned => outcome == WeekOutcome.earned;

  String get eyebrow => switch (outcome) {
    WeekOutcome.earned => 'WEEK COMPLETE',
    WeekOutcome.oneLeft => 'ALMOST THERE',
    _ => weekOver ? 'LAST WEEK' : 'YOUR WEEK',
  };

  String get headline => switch (outcome) {
    WeekOutcome.earned =>
      weekOver ? 'You earned last week.' : 'You earned this week.',
    WeekOutcome.oneLeft => 'One run left.',
    WeekOutcome.forgiven => "We've forgiven this one.",
    WeekOutcome.other => 'You still got out there.',
  };

  String get subline {
    switch (outcome) {
      case WeekOutcome.earned:
        if (planComplete) {
          return ringGoal == 1
              ? 'Your planned run is done'
              : 'All $ringGoal runs done';
        }
        return runDays == 1 ? 'You ran on 1 day' : 'You ran on $runDays days';
      case WeekOutcome.oneLeft:
        final run = needsPlannedRun ? "Do today's planned run" : 'Run today';
        return streakWeeks == 0
            ? '$run to earn this week.'
            : '$run to earn your ${_ordinal(streakWeeks + 1)} week in a row.';
      case WeekOutcome.forgiven:
        return 'Your $streakWeeks-week streak carries on.';
      case WeekOutcome.other:
        return shelf.any((w) => w.state == ShelfState.won)
            ? 'The weeks you earned stay yours.'
            : 'Every run counts.';
    }
  }

  String get cardTitle => switch (outcome) {
    WeekOutcome.earned =>
      weekOver ? 'You earned last week' : 'You earned this week',
    WeekOutcome.oneLeft => 'One run left this week',
    _ => 'Your week is ready',
  };

  static String _ordinal(int n) {
    if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
    return switch (n % 10) {
      1 => '${n}st',
      2 => '${n}nd',
      3 => '${n}rd',
      _ => '${n}th',
    };
  }
}

/// The report for the week starting [weekMonday], or null when nothing was
/// run in it: an empty week gets no card and no notification.
WeekReport? buildWeekReport({
  required List<RunRecord> runs,
  required DateTime now,
  required DateTime weekMonday,
  required int weeklyTarget,
  MaterializedPlan? plan,
  bool isPro = true,
  Map<DateTime, int> earnedDays = const {},
  RunBestEffort? newBest,
}) {
  final weekEnd = _addDays(weekMonday, 7);
  final weekRuns = [
    for (final r in runs)
      if (!r.date.isBefore(weekMonday) && r.date.isBefore(weekEnd)) r,
  ];
  if (weekRuns.isEmpty) return null;

  final today = DateTime(now.year, now.month, now.day);
  final weekOver = !today.isBefore(weekEnd);
  final asOf = weekOver
      ? DateTime(weekEnd.year, weekEnd.month, weekEnd.day - 1, 23, 59)
      : now;
  final upToWeek = [
    for (final r in runs)
      if (r.date.isBefore(weekEnd)) r,
  ];
  final completed = ConsistencyService.completedPlanWeeks(plan, now: now);

  ConsistencyData streakAt(Iterable<RunRecord> from, DateTime at) =>
      ConsistencyService.fromRunDates(
        from.map((r) => r.date),
        now: at,
        weeklyTarget: weeklyTarget,
        completedPlanWeeks: completed,
        earnedDays: earnedDays,
      );
  final atWeek = streakAt(upToWeek, asOf);
  // Forgiveness is only known once the week is behind us.
  final forgiven = streakAt(runs, now).forgivenWeeks;

  final earned = atWeek.goodWeeks.contains(weekMonday);
  final runDays = atWeek.runDaysByWeek[weekMonday] ?? 0;

  final planWeek = _planWeek(plan, weekMonday);
  final progress = planWeek == null
      ? null
      : planWeekProgress(
          planWeek,
          weekMonday: weekMonday,
          now: asOf,
          planStart: plan!.planStartDate,
        );
  final hasPlanRuns = progress != null && progress.scheduled > 0;
  final planComplete = hasPlanRuns && progress.done == progress.scheduled;

  // Can one more run today still earn it, by either route?
  var oneLeftByDays = false;
  var oneLeftByPlan = false;
  if (!earned && !weekOver) {
    final ranToday = weekRuns.any(
      (r) => DateTime(r.date.year, r.date.month, r.date.day) == today,
    );
    oneLeftByDays = !ranToday && weeklyTarget - runDays == 1;
    oneLeftByPlan =
        hasPlanRuns &&
        progress.open > 0 &&
        progress.scheduled - progress.done == 1;
  }

  final int ringDone;
  final int ringGoal;
  if (earned) {
    final n = planComplete
        ? progress.scheduled
        : (runDays < weeklyTarget ? runDays : weeklyTarget);
    ringDone = ringGoal = n;
  } else if (hasPlanRuns && !oneLeftByDays) {
    ringDone = progress.done;
    ringGoal = progress.scheduled;
  } else {
    ringDone = runDays;
    ringGoal = weeklyTarget;
  }

  return WeekReport(
    weekMonday: weekMonday,
    weekOver: weekOver,
    outcome: earned
        ? WeekOutcome.earned
        : oneLeftByDays || oneLeftByPlan
        ? WeekOutcome.oneLeft
        : weekOver && forgiven.contains(weekMonday)
        ? WeekOutcome.forgiven
        : WeekOutcome.other,
    ringDone: ringDone,
    ringGoal: ringGoal,
    planComplete: planComplete,
    needsPlannedRun: oneLeftByPlan && !oneLeftByDays,
    streakWeeks: atWeek.currentStreak,
    runDays: runDays,
    weeklyTarget: weeklyTarget,
    runCount: weekRuns.length,
    distanceKm: _km(weekRuns),
    movingSeconds: weekRuns.fold(0, (sum, r) => sum + r.durationSeconds),
    highlight: _highlight(upToWeek, weekRuns, weekMonday, newBest),
    shelf: _shelf(upToWeek, weekMonday, atWeek.goodWeeks, forgiven),
    next: _nextWeek(plan, weekEnd, isPro),
  );
}

/// Reads what [buildWeekReport] needs from the phone.
Future<WeekReport?> loadWeekReport({
  DateTime? now,
  DateTime? weekMonday,
}) async {
  final at = now ?? DateTime.now();
  final monday = weekMonday ?? weekReportMonday(at);
  final db = DatabaseService.instance;
  final runs = await db.getAllRuns();

  MaterializedPlan? plan;
  try {
    if ((await EngineMemoryService().load()).hasRacePlan) {
      plan = await PlanStore.instance.load();
    }
  } catch (e) {
    debugPrint('[WeekReport] plan skipped: $e');
  }

  RunBestEffort? newBest;
  try {
    final weekEnd = _addDays(monday, 7);
    for (final r in runs) {
      if (r.id == null ||
          r.date.isBefore(monday) ||
          !r.date.isBefore(weekEnd)) {
        continue;
      }
      final best = pickNewBest(await db.getRunBestEfforts('${r.id}'));
      if (best != null &&
          (newBest == null || best.category.index > newBest.category.index)) {
        newBest = best;
      }
    }
  } catch (e) {
    debugPrint('[WeekReport] best efforts skipped: $e');
  }

  return buildWeekReport(
    runs: runs,
    now: at,
    weekMonday: monday,
    weeklyTarget: await ConsistencyService.weeklyTarget(),
    plan: plan,
    isPro: RevenueCatService.isProNotifier.value,
    earnedDays: await ConsistencyService.earnedDays(),
    newBest: newBest,
  );
}

DateTime _addDays(DateTime d, int days) =>
    DateTime(d.year, d.month, d.day + days);

DateTime _mondayOf(DateTime d) => _addDays(d, -(d.weekday - 1));

double _km(Iterable<RunRecord> runs) =>
    runs.fold(0.0, (sum, r) => sum + r.distanceKm);

MaterializedWeek? _planWeek(MaterializedPlan? plan, DateTime monday) {
  if (plan == null) return null;
  for (final week in plan.weeks) {
    final start = _mondayOf(
      PlanCalendar.dateFor(plan.builtAt, week.weekNumber, 0),
    );
    if (start == monday) return week;
  }
  return null;
}

/// The first of these that is true: a new best, the longest run yet, the
/// biggest week in eight, otherwise the running total.
WeekHighlight _highlight(
  List<RunRecord> upToWeek,
  List<RunRecord> weekRuns,
  DateTime monday,
  RunBestEffort? newBest,
) {
  if (newBest != null) {
    return WeekHighlight(
      HighlightKind.newBest,
      category: newBest.category,
      seconds: newBest.elapsedSeconds,
    );
  }

  final prior = [
    for (final r in upToWeek)
      if (r.date.isBefore(monday)) r,
  ];
  double longest(Iterable<RunRecord> runs) =>
      runs.fold(0.0, (max, r) => r.distanceKm > max ? r.distanceKm : max);
  final weekLongest = longest(weekRuns);
  if (prior.isNotEmpty && weekLongest > longest(prior)) {
    return WeekHighlight(HighlightKind.longestRun, km: weekLongest);
  }

  final weekKm = _km(weekRuns);
  var weeksRun = 0;
  var biggest = true;
  for (var i = 1; i <= 7; i++) {
    final from = _addDays(monday, -7 * i);
    final to = _addDays(from, 7);
    final km = _km(
      prior.where((r) => !r.date.isBefore(from) && r.date.isBefore(to)),
    );
    if (km > 0) weeksRun++;
    if (km >= weekKm) biggest = false;
  }
  // With fewer weeks behind them, "biggest in eight" would say very little.
  if (biggest && weeksRun >= 3) {
    return WeekHighlight(HighlightKind.biggestWeek, km: weekKm);
  }

  return WeekHighlight(
    HighlightKind.total,
    runs: upToWeek.length,
    km: _km(upToWeek),
  );
}

/// Up to six weeks ending with [monday], never from before the first run.
List<ShelfWeek> _shelf(
  List<RunRecord> upToWeek,
  DateTime monday,
  Set<DateTime> good,
  Set<DateTime> forgiven,
) {
  final first = upToWeek
      .map((r) => r.date)
      .reduce((a, b) => a.isBefore(b) ? a : b);
  final firstMonday = _mondayOf(first);
  final out = <ShelfWeek>[];
  for (var i = 5; i >= 0; i--) {
    final week = _addDays(monday, -7 * i);
    if (week.isBefore(firstMonday)) continue;
    out.add(
      ShelfWeek(
        week,
        good.contains(week)
            ? ShelfState.won
            : forgiven.contains(week)
            ? ShelfState.forgiven
            : week == monday
            ? ShelfState.open
            : ShelfState.missed,
      ),
    );
  }
  return out;
}

NextWeek? _nextWeek(MaterializedPlan? plan, DateTime monday, bool isPro) {
  final week = _planWeek(plan, monday);
  if (week == null) return null;
  final start = plan!.planStartDate;
  final days = [
    for (final d in week.days)
      if (!d.isRest &&
          !_addDays(
            monday,
            d.weekday,
          ).isBefore(DateTime(start.year, start.month, start.day)))
        d,
  ];
  if (days.isEmpty) return null;
  if (isPlanWeekLocked(weekNumber: week.weekNumber, isPro: isPro)) {
    return NextWeek(runs: days.length);
  }
  double? longKm;
  for (final d in days) {
    if (d.intent == WorkoutIntent.endurance && d.plannedKm > 0) {
      longKm = d.plannedKm;
    }
  }
  final km = days.fold(0.0, (sum, d) => sum + d.plannedKm);
  return NextWeek(runs: days.length, km: km > 0 ? km : null, longKm: longKm);
}
