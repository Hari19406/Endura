// lib/services/consistency_service.dart

import 'package:shared_preferences/shared_preferences.dart';
import '../utils/database_service.dart';

class ConsistencyData {
  final int currentStreak; // consecutive weeks target was hit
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

  static Future<ConsistencyData> compute() async {
    final target = await weeklyTarget();
    final allRuns = await DatabaseService.instance.getAllRuns();
    return fromRunDates(
      allRuns.map((r) => r.date),
      now: DateTime.now(),
      weeklyTarget: target,
    );
  }

  /// Pure core of [compute]: streaks from run dates alone, so the You →
  /// Stats Consistency card and Home share one definition of a streak.
  static ConsistencyData fromRunDates(
    Iterable<DateTime> runDates, {
    required DateTime now,
    required int weeklyTarget,
  }) {
    final allDates = runDates.toList();
    if (allDates.isEmpty) {
      return ConsistencyData(
        currentStreak: 0,
        longestStreak: 0,
        runsThisWeek: 0,
        weeklyTarget: weeklyTarget,
        targetHitThisWeek: false,
      );
    }

    // Runs this week (Mon–Sun) — count unique days run, not raw run rows,
    // so multiple runs logged on the same day (e.g. a workout + a free run)
    // only count once toward the weekly target.
    final thisWeekStart = _getWeekStart(now);
    final daysRunThisWeek = <String>{};
    for (final d in allDates) {
      if (d.isAfter(thisWeekStart) || _isSameDay(d, thisWeekStart)) {
        daysRunThisWeek.add('${d.year}-${d.month}-${d.day}');
      }
    }
    final runsThisWeek = daysRunThisWeek.length;

    final targetHitThisWeek = runsThisWeek >= weeklyTarget;

    // Build weekly run-day counts going back up to 52 weeks — unique days
    // per week, not raw run rows, for the same reason as above.
    // key = week start date string, value = set of unique day keys run that week
    final Map<String, Set<String>> weekDaySets = {};
    for (final d in allDates) {
      final weekStart = _getWeekStart(d);
      final weekKey = '${weekStart.year}-${weekStart.month}-${weekStart.day}';
      final dayKey = '${d.year}-${d.month}-${d.day}';
      weekDaySets.putIfAbsent(weekKey, () => <String>{}).add(dayKey);
    }
    final Map<String, int> weekCounts = weekDaySets.map(
      (key, days) => MapEntry(key, days.length),
    );

    // Calculate current streak — count consecutive past weeks where target was hit
    // Start from last completed week (not current week)
    int currentStreak = 0;
    int longestStreak = 0;
    int tempStreak = 0;

    // If current week target already hit, count it
    if (targetHitThisWeek) currentStreak = 1;

    // Walk backwards week by week starting from last week
    for (int w = 1; w <= 52; w++) {
      final weekStart = _getWeekStart(
        DateTime(now.year, now.month, now.day - w * 7),
      );
      final key = '${weekStart.year}-${weekStart.month}-${weekStart.day}';
      final count = weekCounts[key] ?? 0;

      if (count >= weeklyTarget) {
        currentStreak++;
      } else {
        break; // streak broken — stop counting
      }
    }

    // Calculate longest streak — walk all weeks chronologically
    // Sorted by date, not by key: the keys aren't zero-padded, so a string
    // sort put '2026-10-5' before '2026-9-28' and broke long streaks apart.
    DateTime parseWeekKey(String key) {
      final parts = key.split('-');
      return DateTime(
        int.parse(parts[0]),
        int.parse(parts[1]),
        int.parse(parts[2]),
      );
    }

    final sortedWeeks =
        weekCounts.entries
            .map((e) => MapEntry(parseWeekKey(e.key), e.value))
            .toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    DateTime? prevWeekStart;

    for (final week in sortedWeeks) {
      final weekStart = week.key;
      final count = week.value;

      // Check if this week is consecutive with previous week. Calendar
      // arithmetic, not difference().inDays: a DST change makes the gap
      // 6 days 23 h, which inDays rounds down to 6.
      final isConsecutive =
          prevWeekStart != null &&
          weekStart ==
              DateTime(
                prevWeekStart.year,
                prevWeekStart.month,
                prevWeekStart.day + 7,
              );

      if (count >= weeklyTarget) {
        if (isConsecutive || prevWeekStart == null) {
          tempStreak++;
        } else {
          tempStreak = 1; // gap — reset
        }
        if (tempStreak > longestStreak) longestStreak = tempStreak;
      } else {
        tempStreak = 0;
      }

      prevWeekStart = weekStart;
    }

    // Longest streak can't be less than current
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

  static bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }
}
