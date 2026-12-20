// lib/utils/activity_heatmap.dart
//
// Data behind the You → Stats Consistency card: run distance per calendar
// day over the last 12 months, a 0–4 intensity level per day, which weeks
// hit the runs-per-week target, and the weekly streak (from
// ConsistencyService, so the card and Home agree on what a streak is).
// Pure — the screen passes in runs it already loaded.

import '../services/consistency_service.dart';

/// One run as the heatmap needs it.
class HeatmapRun {
  final DateTime date;
  final double km;

  /// Local run id, so a tapped day can open the run. Null in tests / when
  /// the source has none.
  final int? runId;

  const HeatmapRun({required this.date, required this.km, this.runId});
}

class ActivityDay {
  /// Local midnight.
  final DateTime date;
  final List<HeatmapRun> runs;

  const ActivityDay(this.date, this.runs);

  double get km => runs.fold(0.0, (sum, r) => sum + r.km);
}

class ActivityHeatmapData {
  /// Monday of the first (leftmost) column.
  final DateTime firstMonday;

  /// Columns, oldest first; the last one is the current week.
  final int weekCount;

  /// Local midnight of today.
  final DateTime today;

  /// Days with at least one run inside the range, keyed by local midnight.
  final Map<DateTime, ActivityDay> days;

  /// Day distance that counts as a full-strength cell (90th percentile of
  /// active days), so levels are relative to this runner's own running.
  final double fullKm;

  final ConsistencyData streak;

  /// Mondays of weeks whose planned runs were all done.
  final Set<DateTime> completedPlanWeeks;

  /// Weeks earned before a target change (ConsistencyService.earnedDays).
  final Map<DateTime, int> earnedDays;

  const ActivityHeatmapData._({
    required this.firstMonday,
    required this.weekCount,
    required this.today,
    required this.days,
    required this.fullKm,
    required this.streak,
    required this.completedPlanWeeks,
    required this.earnedDays,
  });

  /// [weekCount] = 53 shows the current week plus the 52 before it.
  factory ActivityHeatmapData.build({
    required List<HeatmapRun> runs,
    required DateTime now,
    required int weeklyTarget,
    int weekCount = 53,
    Set<DateTime> completedPlanWeeks = const {},
    Map<DateTime, int> earnedDays = const {},
  }) {
    final today = dateOnly(now);
    final firstMonday = addDays(mondayOf(today), -7 * (weekCount - 1));

    final byDay = <DateTime, List<HeatmapRun>>{};
    for (final r in runs) {
      final day = dateOnly(r.date);
      if (day.isBefore(firstMonday) || day.isAfter(today)) continue;
      byDay.putIfAbsent(day, () => []).add(r);
    }
    final days = {
      for (final e in byDay.entries)
        e.key: ActivityDay(
          e.key,
          e.value..sort((a, b) => a.date.compareTo(b.date)),
        ),
    };

    final kms = days.values.map((d) => d.km).toList()..sort();
    final fullKm = kms.isEmpty
        ? 0.0
        : kms[((kms.length * 0.9).ceil() - 1).clamp(0, kms.length - 1)];

    return ActivityHeatmapData._(
      firstMonday: firstMonday,
      weekCount: weekCount,
      today: today,
      days: days,
      fullKm: fullKm,
      streak: ConsistencyService.fromRunDates(
        runs.map((r) => r.date),
        now: now,
        weeklyTarget: weeklyTarget,
        completedPlanWeeks: completedPlanWeeks,
        earnedDays: earnedDays,
      ),
      completedPlanWeeks: completedPlanWeeks,
      earnedDays: earnedDays,
    );
  }

  bool get isEmpty => days.isEmpty;
  int get activeDays => days.length;
  double get totalKm => days.values.fold(0.0, (sum, d) => sum + d.km);

  DateTime dayAt(int week, int weekday) =>
      addDays(firstMonday, week * 7 + weekday);

  ActivityDay? dayFor(DateTime date) => days[dateOnly(date)];

  /// 0 = rest day, 1–4 = share of [fullKm] (≤25%, ≤50%, ≤80%, above).
  int levelFor(DateTime date) {
    final day = days[dateOnly(date)];
    if (day == null || fullKm <= 0) return 0;
    final ratio = day.km / fullKm;
    if (ratio <= 0.25) return 1;
    if (ratio <= 0.5) return 2;
    if (ratio <= 0.8) return 3;
    return 4;
  }

  /// Days run in column [week] — the count the weekly target is measured in.
  int daysRunInWeek(int week) {
    var n = 0;
    for (var i = 0; i < 7; i++) {
      if (days.containsKey(dayAt(week, i))) n++;
    }
    return n;
  }

  bool weekHit(int week) =>
      daysRunInWeek(week) >= streak.weeklyTarget ||
      completedPlanWeeks.contains(dayAt(week, 0)) ||
      streak.goodWeeks.contains(dayAt(week, 0));

  /// Most recent day with a run, or null.
  DateTime? get lastActiveDay =>
      days.isEmpty ? null : days.keys.reduce((a, b) => a.isAfter(b) ? a : b);

  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Calendar arithmetic (not Duration) so DST never shifts the date.
  static DateTime addDays(DateTime d, int days) =>
      DateTime(d.year, d.month, d.day + days);

  static DateTime mondayOf(DateTime d) =>
      addDays(dateOnly(d), -(d.weekday - 1));
}
