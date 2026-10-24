/// What the athlete has actually run lately — the re-plan baseline, so a
/// second plan starts from today's fitness instead of the weekly volume they
/// typed in at their very first onboarding.
library;

import '../utils/plan_calendar.dart';

/// Completed Monday-aligned weeks looked at (the current, partial week is
/// never counted).
const int kRecentVolumeWeeks = 4;

/// The best this many of those weeks are averaged, so one taper, sick or
/// travel week does not drag the baseline down.
const int kRecentVolumeBestWeeks = 3;

/// Fewer weeks with any running than this and there is no honest number.
const int kRecentVolumeMinActiveWeeks = 2;

/// Average weekly km over the best [kRecentVolumeBestWeeks] of the last
/// [kRecentVolumeWeeks] completed weeks before [today], or null when fewer
/// than [kRecentVolumeMinActiveWeeks] of them have any runs.
double? recentWeeklyKm(
  Iterable<(DateTime date, double km)> runs, {
  required DateTime today,
}) {
  final thisMonday = PlanCalendar.mondayOf(today);
  final weeks = List<double>.filled(kRecentVolumeWeeks, 0);
  for (final (date, km) in runs) {
    if (km <= 0) continue;
    final monday = PlanCalendar.mondayOf(date);
    for (var k = 1; k <= kRecentVolumeWeeks; k++) {
      final start = DateTime(
        thisMonday.year,
        thisMonday.month,
        thisMonday.day - 7 * k,
      );
      if (monday == start) {
        weeks[k - 1] += km;
        break;
      }
    }
  }
  if (weeks.where((w) => w > 0).length < kRecentVolumeMinActiveWeeks) {
    return null;
  }
  weeks.sort((a, b) => b.compareTo(a));
  final best = weeks.take(kRecentVolumeBestWeeks);
  return best.reduce((a, b) => a + b) / best.length;
}
