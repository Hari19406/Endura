/// Regression: Personal Records ignored the km/mi preference — paces always
/// read "/km" and the longest run always read "km". The records themselves
/// are computed in km/seconds exactly as before; only the display changes.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/pr_engine.dart';
import 'package:run_app/services/best_efforts_service.dart';
import 'package:run_app/utils/database_service.dart' show BestEffortRecord;

Run _run(double km, int seconds, DateTime date) =>
    Run(distanceKm: km, durationSeconds: seconds, date: date);

BestEffortRecord _effort(DistanceCategory c, int seconds) => BestEffortRecord(
  id: 'be-${c.name}',
  runId: 'r-${c.name}',
  category: c,
  elapsedSeconds: seconds,
  recordedAt: DateTime(2026, 9, 14),
);

void main() {
  final runs = [
    _run(10, 3000, DateTime(2026, 9, 1)), // 5:00 /km, longest
    _run(5, 1300, DateTime(2026, 9, 3)), // 4:20 /km, fastest
  ];
  final efforts = {DistanceCategory.k5: _effort(DistanceCategory.k5, 1300)};

  test('km (default) keeps the existing output', () {
    final pr = PREngine(runs, bestEfforts: efforts).calculate();
    expect(pr.bestAvgPace.value, '4:20');
    expect(pr.bestAvgPace.unit, '/km');
    expect(pr.longestRun.value, '10.0');
    expect(pr.longestRun.unit, 'km');
    expect(pr.best5K!.value, '21:40');
    expect(pr.best5K!.unit, '4:20 /km');
  });

  test('miles: paces read /mi and the longest run reads mi', () {
    final pr = PREngine(runs, bestEfforts: efforts, useMiles: true).calculate();
    // 260 s/km × 1.609344 = 418.4 s/mi → 6:58
    expect(pr.bestAvgPace.value, '6:58');
    expect(pr.bestAvgPace.unit, '/mi');
    // 10 km = 6.21 mi
    expect(pr.longestRun.value, '6.2');
    expect(pr.longestRun.unit, 'mi');
    // Record time is unit-independent; only its pace converts.
    expect(pr.best5K!.value, '21:40');
    expect(pr.best5K!.unit, '6:58 /mi');
  });

  test('miles with no runs: placeholder units follow the preference', () {
    final pr = PREngine(const [], useMiles: true).calculate();
    expect(pr.bestAvgPace.unit, '/mi');
    expect(pr.longestRun.unit, 'mi');
  });

  test('unit choice never changes which run holds the record', () {
    final km = PREngine(runs, bestEfforts: efforts).calculate();
    final mi = PREngine(runs, bestEfforts: efforts, useMiles: true).calculate();
    expect(mi.longestRun.setOn, km.longestRun.setOn);
    expect(mi.bestAvgPace.setOn, km.bestAvgPace.setOn);
    expect(mi.best5K!.setOn, km.best5K!.setOn);
  });
}
