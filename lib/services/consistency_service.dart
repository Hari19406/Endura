// lib/services/consistency_service.dart

import 'package:shared_preferences/shared_preferences.dart';
import '../engines/plan/materialized_plan.dart';
import '../screens/calendar_day_status.dart';
import '../utils/database_service.dart';
import '../utils/plan_calendar.dart';

class ConsistencyData {
  final int currentStreak; // consecutive good weeks
  final int longestStreak; // all-time best streak
  final int runsThisWeek; // runs completed this week
  final int weeklyTarget; // user's target from onboarding
  final bool targetHitThisWeek; // whether target already hit this week

  const ConsistencyData({
    required this.currentStreak,
    required this.longestStreak,
    required this.runsThisWeek,
    required this.weeklyTarget,
    required this.targetHitThisWeek,
  });

  // Completion percentage 0.0 to 1.0
  double get completionRatio =>
      weeklyTarget > 0 ? (runsThisWeek / weeklyTarget).clamp(0.0, 1.0) : 0.0;
}

class ConsistencyService {
  /// The user's runs-per-week target from onboarding / Settings (1–7).
  static Future<int> weeklyTarget() async {
    final prefs = await SharedPreferences.getInstance();
    final storedValue = prefs.getInt('runs_per_week');
    return (storedValue ?? 4).clamp(1, 7);
  }

  /// A week is good when the athlete ran on [weeklyTarget] days, or finished
  /// every run their plan asked for that week. [plan] supplies the second.
  static Future<ConsistencyData> compute({MaterializedPlan? plan}) async {
    final target = await weeklyTarget();
    final allRuns = await DatabaseService.instance.getAllRuns();
    final now = DateTime.now();
    return fromRunDates(
      allRuns.map((r) => r.date),
      now: now,
      weeklyTarget: target,
      completedPlanWeeks: completedPlanWeeks(plan, now: now),
    );
  }

  /// Mondays of the [plan] weeks whose planned runs are all done.
  static Set<DateTime> completedPlanWeeks(
    MaterializedPlan? plan, {
    required DateTime now,
  }) {
    if (plan == null) return const {};
    final done = <DateTime>{};
    for (final week in plan.weeks) {
      final monday = _getWeekStart(
        PlanCalendar.dateFor(plan.builtAt, week.weekNumber, 0),
      );
      if (monday.isAfter(now)) continue;
      final p = planWeekProgress(
        week,
        weekMonday: monday,
        now: now,
        planStart: plan.planStartDate,
      );
      if (p.scheduled > 0 && p.done == p.scheduled) done.add(monday);
    }
    return done;
  }

  /// Pure core of [compute], so the You → Stats Consistency card and Home
  /// share one definition of a streak.
  static ConsistencyData fromRunDates(
    Iterable<DateTime> runDates, {
    required DateTime now,
    required int weeklyTarget,
    Set<DateTime> completedPlanWeeks = const {},
  }) {
    // Unique days run per Monday week, so two runs on one day count once.
    final daysByWeek = <DateTime, Set<int>>{};
    for (final d in runDates) {
      daysByWeek
          .putIfAbsent(_getWeekStart(d), () => <int>{})
          .add(d.month * 100 + d.day);
    }

    final thisWeek = _getWeekStart(now);
    final runsThisWeek = daysByWeek[thisWeek]?.length ?? 0;
    final goodWeeks = <DateTime>{
      for (final e in daysByWeek.entries)
        if (e.value.length >= weeklyTarget) e.key,
      ...completedPlanWeeks.map(_getWeekStart),
    };
    final targetHitThisWeek = goodWeeks.contains(thisWeek);

    // Current week counts once it's good; before that the streak still
    // stands on the weeks behind it.
    var currentStreak = targetHitThisWeek ? 1 : 0;
    for (var w = 1; w <= 52; w++) {
      // Calendar arithmetic, not Duration: a DST change must not shift it.
      final monday = DateTime(
        thisWeek.year,
        thisWeek.month,
        thisWeek.day - w * 7,
      );
      if (!goodWeeks.contains(monday)) break;
      currentStreak++;
    }

    var longestStreak = 0;
    var chain = 0;
    DateTime? previous;
    for (final monday in goodWeeks.toList()..sort()) {
      final follows =
          previous != null &&
          monday == DateTime(previous.year, previous.month, previous.day + 7);
      chain = follows ? chain + 1 : 1;
      if (chain > longestStreak) longestStreak = chain;
      previous = monday;
    }
    if (currentStreak > longestStreak) longestStreak = currentStreak;

    return ConsistencyData(
      currentStreak: currentStreak,
      longestStreak: longestStreak,
      runsThisWeek: runsThisWeek,
      weeklyTarget: weeklyTarget,
      targetHitThisWeek: targetHitThisWeek,
    );
  }

  static DateTime _getWeekStart(DateTime date) {
    // Week starts Monday
    // Calendar arithmetic so a DST change can't land on 23:00 the day before.
    final daysFromMonday = date.weekday - 1;
    return DateTime(date.year, date.month, date.day - daysFromMonday);
  }
}
