/// ActivityHeatmapData: 53-week range, per-day totals, intensity levels
/// relative to the runner's own days, and week-target markers.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/utils/activity_heatmap.dart';

final _now = DateTime(2026, 11, 4, 12); // Wednesday

ActivityHeatmapData _build(List<(DateTime, double)> runs, {int target = 4}) =>
    ActivityHeatmapData.build(
      runs: [for (final r in runs) HeatmapRun(date: r.$1, km: r.$2)],
      now: _now,
      weeklyTarget: target,
    );

void main() {
  test('covers this week plus the 52 before, Monday first', () {
    final d = _build(const []);
    expect(d.weekCount, 53);
    expect(d.firstMonday, DateTime(2025, 11, 3));
    expect(d.today, DateTime(2026, 11, 4));
    expect(d.dayAt(52, 2), d.today);
    expect(d.isEmpty, isTrue);
    expect(d.lastActiveDay, isNull);
  });

  test('ignores runs outside the range', () {
    final d = _build([
      (DateTime(2025, 11, 2, 8), 5), // Sunday before the first column
      (DateTime(2025, 11, 3, 8), 5), // first day shown
      (DateTime(2026, 11, 5, 8), 5), // tomorrow
    ]);
    expect(d.activeDays, 1);
    expect(d.dayFor(DateTime(2025, 11, 3)), isNotNull);
  });

  test('sums several runs on one day', () {
    final d = _build([
      (DateTime(2026, 11, 3, 18), 3.0),
      (DateTime(2026, 11, 3, 7), 5.5),
    ]);
    final day = d.dayFor(DateTime(2026, 11, 3))!;
    expect(day.km, 8.5);
    expect(day.runs, hasLength(2));
    expect(d.totalKm, 8.5);
    expect(d.lastActiveDay, DateTime(2026, 11, 3));
  });

  test('levels are relative to the 90th-percentile day', () {
    // Ten days of 1…10 km → full-strength = 9 km.
    final d = _build([
      for (var i = 1; i <= 10; i++) (DateTime(2026, 10, i, 7), i.toDouble()),
    ]);
    expect(d.fullKm, 9);
    expect(d.levelFor(DateTime(2026, 10, 2)), 1); // 22%
    expect(d.levelFor(DateTime(2026, 10, 4)), 2); // 44%
    expect(d.levelFor(DateTime(2026, 10, 7)), 3); // 78%
    expect(d.levelFor(DateTime(2026, 10, 10)), 4);
    expect(d.levelFor(DateTime(2026, 10, 20)), 0); // rest day
  });

  test('a lone first run is full strength', () {
    final d = _build([(DateTime(2026, 11, 2, 7), 3.2)]);
    expect(d.levelFor(DateTime(2026, 11, 2)), 4);
  });

  test('week markers count unique run days against the target', () {
    final d = _build([
      (DateTime(2026, 10, 26, 7), 5),
      (DateTime(2026, 10, 26, 18), 3), // same day
      (DateTime(2026, 10, 28, 7), 5),
      (DateTime(2026, 10, 30, 7), 5),
      (DateTime(2026, 11, 1, 7), 12),
    ]);
    expect(d.daysRunInWeek(51), 4);
    expect(d.weekHit(51), isTrue);
    expect(d.weekHit(52), isFalse);
    expect(d.streak.currentStreak, 1);
  });
}
