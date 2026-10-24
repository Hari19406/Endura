import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/recent_volume.dart';
import 'package:run_app/onboarding/volume_guidance.dart';

void main() {
  // Wednesday; the current week (Mon 19 Oct) is never counted.
  final today = DateTime(2026, 10, 21);
  DateTime weeksAgo(int k, {int day = 1}) =>
      DateTime(2026, 10, 19 - 7 * k + day);

  group('recentWeeklyKm', () {
    test('averages the best 3 of the last 4 completed weeks', () {
      final km = recentWeeklyKm([
        (weeksAgo(1), 30.0),
        (weeksAgo(2), 20.0),
        (weeksAgo(2, day: 3), 10.0), // week 2 = 30
        (weeksAgo(3), 33.0),
        (weeksAgo(4), 8.0), // taper / sick week — dropped
      ], today: today);
      expect(km, closeTo(31, 0.01));
    });

    test('ignores the current week and anything older than 4 weeks', () {
      final km = recentWeeklyKm([
        (today, 100.0),
        (weeksAgo(5), 100.0),
        (weeksAgo(1), 20.0),
        (weeksAgo(2), 20.0),
      ], today: today);
      // Best 3 of [20, 20, 0, 0].
      expect(km, closeTo(40 / 3, 0.01));
    });

    test('null with fewer than 2 weeks of running', () {
      expect(recentWeeklyKm([], today: today), isNull);
      expect(recentWeeklyKm([(weeksAgo(1), 40.0)], today: today), isNull);
      expect(
        recentWeeklyKm([(weeksAgo(1), 40.0), (today, 10.0)], today: today),
        isNull,
      );
    });

    test('Sunday runs belong to their own week', () {
      final km = recentWeeklyKm([
        (DateTime(2026, 10, 18, 20), 10.0), // Sun of week 1
        (DateTime(2026, 10, 11, 7), 10.0), // Sun of week 2
      ], today: today);
      expect(km, closeTo(20 / 3, 0.01));
    });
  });

  group('tierForKm', () {
    test('picks the nearest tier, the lower one on a tie', () {
      expect(OPageWeeklyVolume.tierForKm(32).$1, 'moderate');
      expect(OPageWeeklyVolume.tierForKm(33).$1, 'base');
      expect(OPageWeeklyVolume.tierForKm(20).$1, 'low');
      expect(OPageWeeklyVolume.tierForKm(3).$1, 'none');
      expect(OPageWeeklyVolume.tierForKm(120).$1, 'veryHigh');
    });

    test('stays inside the tiers this athlete is offered', () {
      expect(
        OPageWeeklyVolume.tierForKm(5, minBaselineKm: 25).$1,
        'moderate',
      );
      expect(
        OPageWeeklyVolume.tierForKm(
          60,
          maxBaselineKm: OPageWeeklyVolume.firstTimerMaxBaselineKm,
        ).$1,
        'moderate',
      );
    });
  });

  group('re-plan step-up cap', () {
    int rec({int? previous, double base = 75}) => VolumeGuidance.resolve(
      goal: 'marathon',
      experienceBridged: 'advanced',
      baselineWeeklyKm: base,
      selectedRuns: 4,
      previousRuns: previous,
    ).recommendedRuns;

    test('climbs at most one day above the last plan', () {
      expect(rec(), 5);
      expect(rec(previous: 3), 4);
      expect(rec(previous: 4), 5);
      expect(rec(previous: 5), 5);
    });

    test('stepping down is not limited', () {
      final low = VolumeGuidance.resolve(
        goal: '5k',
        experienceBridged: 'beginner',
        baselineWeeklyKm: 0,
        selectedRuns: 3,
      ).recommendedRuns;
      final replan = VolumeGuidance.resolve(
        goal: '5k',
        experienceBridged: 'beginner',
        baselineWeeklyKm: 0,
        selectedRuns: 3,
        previousRuns: 6,
      ).recommendedRuns;
      expect(replan, low);
    });

    test('last-plan line', () {
      expect(
        OPageRunsPerWeek.lastPlanLine(previous: 4, recommended: 4),
        'Same as your last plan: 4 days.',
      );
      expect(
        OPageRunsPerWeek.lastPlanLine(previous: 4, recommended: 5),
        'Last plan: 4 days · Now recommended: 5.',
      );
    });
  });
}
