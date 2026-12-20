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
  final bool lastWeekForgiven; // last week was missed but kept the streak
  final Set<DateTime> goodWeeks; // Mondays of every earned week
  final Set<DateTime> forgivenWeeks; // missed Mondays that kept a streak
  final Map<DateTime, int> runDaysByWeek; // Monday to days run

  const ConsistencyData({
    required this.currentStreak,
    required this.longestStreak,
    required this.runsThisWeek,
    required this.weeklyTarget,
    required this.targetHitThisWeek,
    this.lastWeekForgiven = false,
    this.goodWeeks = const {},
    this.forgivenWeeks = const {},
    this.runDaysByWeek = const {},
  });

  // Completion percentage 0.0 to 1.0
  double get completionRatio =>
      weeklyTarget > 0 ? (runsThisWeek / weeklyTarget).clamp(0.0, 1.0) : 0.0;
}

class ConsistencyService {
  /// One missed week is forgiven in every run of this many.
  static const forgiveEveryWeeks = 4;

  static const earnedWeeksKey = 'earned_weeks';

  /// Weeks already earned, as Monday to the run days it took. Kept so raising
  /// the weekly target (or replacing the plan) can't take a week away.
  static Future<Map<DateTime, int>> earnedDays() async {
    final prefs = await SharedPreferences.getInstance();
    final out = <DateTime, int>{};
    for (final entry in prefs.getStringList(earnedWeeksKey) ?? const []) {
      final parts = entry.split(':');
      final monday = DateTime.tryParse(parts.first);
      final days = parts.length == 2 ? int.tryParse(parts.last) : null;
      if (monday != null && days != null && days > 0) out[monday] = days;
    }
    return out;
  }

  /// For sign-out: the next person earns their own.
  static Future<void> forgetEarnedWeeks() async =>
      (await SharedPreferences.getInstance()).remove(earnedWeeksKey);

  static Future<void> _remember(
    Map<DateTime, int> known,
    ConsistencyData data,
  ) async {
    final added = <DateTime, int>{};
    for (final monday in data.goodWeeks) {
      final ran = data.runDaysByWeek[monday] ?? 0;
      if (ran == 0 || known.containsKey(monday)) continue;
      added[monday] = ran < data.weeklyTarget ? ran : data.weeklyTarget;
    }
    if (added.isEmpty) return;
    String key(DateTime d) =>
        '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
    await (await SharedPreferences.getInstance()).setStringList(
      earnedWeeksKey,
      [
        for (final e in {...known, ...added}.entries)
          '${key(e.key)}:${e.value}',
      ],
    );
  }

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
    final earned = await earnedDays();
    final data = fromRunDates(
      allRuns.map((r) => r.date),
      now: now,
      weeklyTarget: target,
      completedPlanWeeks: completedPlanWeeks(plan, now: now),
      earnedDays: earned,
    );
    await _remember(earned, data);
    return data;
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
    Map<DateTime, int> earnedDays = const {},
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
        if (e.value.length >= weeklyTarget ||
            (earnedDays[e.key] != null && e.value.length >= earnedDays[e.key]!))
          e.key,
      ...completedPlanWeeks.map(_getWeekStart),
    };
    final targetHitThisWeek = goodWeeks.contains(thisWeek);

    // Walk the finished weeks oldest first. A missed one is forgiven (adds
    // nothing, keeps the streak) unless another was forgiven just before it.
    var streak = 0;
    var longestStreak = 0;
    var sinceForgiven = forgiveEveryWeeks; // weeks since the last one
    final forgiven = <DateTime>{};
    var monday = goodWeeks.fold(thisWeek, (a, b) => b.isBefore(a) ? b : a);
    while (monday.isBefore(thisWeek)) {
      sinceForgiven++;
      if (goodWeeks.contains(monday)) {
        streak++;
      } else if (streak > 0 && sinceForgiven >= forgiveEveryWeeks) {
        sinceForgiven = 0;
        forgiven.add(monday);
      } else {
        streak = 0;
      }
      if (streak > longestStreak) longestStreak = streak;
      // Calendar arithmetic, not Duration: a DST change must not shift it.
      monday = DateTime(monday.year, monday.month, monday.day + 7);
    }

    // The current week counts once it's good; until it ends it can't be
    // missed.
    final currentStreak = streak + (targetHitThisWeek ? 1 : 0);
    if (currentStreak > longestStreak) longestStreak = currentStreak;

    return ConsistencyData(
      currentStreak: currentStreak,
      longestStreak: longestStreak,
      runsThisWeek: runsThisWeek,
      weeklyTarget: weeklyTarget,
      targetHitThisWeek: targetHitThisWeek,
      lastWeekForgiven: sinceForgiven == 0,
      goodWeeks: goodWeeks,
      forgivenWeeks: forgiven,
      runDaysByWeek: {
        for (final e in daysByWeek.entries) e.key: e.value.length,
      },
    );
  }

  static DateTime _getWeekStart(DateTime date) {
    // Week starts Monday
    // Calendar arithmetic so a DST change can't land on 23:00 the day before.
    final daysFromMonday = date.weekday - 1;
    return DateTime(date.year, date.month, date.day - daysFromMonday);
  }
}
