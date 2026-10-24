import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/volume_guidance.dart';

void main() {
  test('half and full marathons never recommend fewer than 4 days', () {
    for (final goal in const ['half_marathon', 'marathon']) {
      for (final base in const [0.0, 15.0, 30.0, 50.0]) {
        final g = VolumeGuidance.resolve(
          goal: goal,
          experienceBridged: 'intermediate',
          baselineWeeklyKm: base,
          selectedRuns: 4,
        );
        expect(
          g.recommendedRuns,
          greaterThanOrEqualTo(g.maxRuns < 4 ? g.maxRuns : 4),
          reason: '$goal base=$base -> ${g.recommendedRuns}',
        );
      }
    }
  });

  group('per-goal recommendation rules', () {
    int rec(
      String goal, {
      String exp = 'intermediate',
      double base = 20,
      bool firstTimer = false,
    }) => VolumeGuidance.resolve(
      goal: goal,
      experienceBridged: exp,
      baselineWeeklyKm: base,
      selectedRuns: 3,
      isFirstTimer: firstTimer,
    ).recommendedRuns;

    test('first-timers get 3, or 4 once they run 15 km a week', () {
      for (final goal in const ['5k', '10k', 'half_marathon', 'marathon']) {
        for (final base in const [0.0, 5.0, 14.9]) {
          expect(
            rec(goal, exp: 'beginner', base: base, firstTimer: true),
            3,
            reason: '$goal base=$base',
          );
        }
        // 4 unless the safety gate caps this base lower (first marathon on
        // 15 km/week is capped at 3).
        final max = VolumeGuidance.resolve(
          goal: goal,
          experienceBridged: 'beginner',
          baselineWeeklyKm: 15,
          selectedRuns: 3,
        ).maxRuns;
        expect(
          rec(goal, exp: 'beginner', base: 15, firstTimer: true),
          max < 4 ? max : 4,
          reason: goal,
        );
      }
    });

    test('run faster recommends at least 4 days', () {
      for (final exp in const ['beginner', 'intermediate', 'advanced']) {
        for (final base in const [0.0, 10.0, 20.0, 40.0]) {
          final g = VolumeGuidance.resolve(
            goal: 'run_faster',
            experienceBridged: exp,
            baselineWeeklyKm: base,
            selectedRuns: 3,
          );
          expect(
            g.recommendedRuns,
            greaterThanOrEqualTo(g.maxRuns < 4 ? g.maxRuns : 4),
            reason: '$exp base=$base',
          );
        }
      }
    });

    test('general fitness tops out at 4, 5 for advanced', () {
      for (final base in const [0.0, 20.0, 40.0, 80.0]) {
        expect(
          rec('fitness', exp: 'beginner', base: base),
          lessThanOrEqualTo(4),
        );
        expect(
          rec('fitness', exp: 'intermediate', base: base),
          lessThanOrEqualTo(4),
        );
        expect(
          rec('fitness', exp: 'advanced', base: base),
          lessThanOrEqualTo(5),
        );
      }
      expect(rec('fitness', exp: 'advanced', base: 80), 5);
    });

    test('race goals keep their existing recommendations', () {
      expect(rec('10k'), 3);
      expect(rec('5k', exp: 'advanced', base: 60), lessThanOrEqualTo(5));
      expect(rec('marathon', base: 40), greaterThanOrEqualTo(4));
    });
  });

  test('feedback follows the selection relative to the recommendation', () {
    String f(int sel) => OPageRunsPerWeek.feedbackFor(
      selected: sel,
      recommended: 4,
      goal: '10k',
    );
    expect(f(4), OPageRunsPerWeek.rationaleFor('10k', 4));
    expect(f(3), contains('each run gets longer'));
    expect(f(5), contains('less recovery'));
  });

  test('open goals and first-timers get their own rationale', () {
    final generic = OPageRunsPerWeek.rationaleFor('5k', 3);
    expect(OPageRunsPerWeek.rationaleFor('fitness', 4), contains('consistent'));
    expect(
      OPageRunsPerWeek.rationaleFor('run_faster', 4),
      contains('speed sessions'),
    );
    for (final goal in const ['5k', '10k', 'half_marathon', 'marathon']) {
      expect(
        OPageRunsPerWeek.rationaleFor(goal, 3, isFirstTimer: true),
        contains('first race'),
      );
    }
    expect(OPageRunsPerWeek.rationaleFor('5k', 3), generic);
    expect(
      OPageRunsPerWeek.feedbackFor(
        selected: 3,
        recommended: 3,
        goal: '5k',
        isFirstTimer: true,
      ),
      contains('first race'),
    );
  });

  test("basis line names the athlete's weekly volume when known", () {
    String b(double km, {bool rec = true, bool miles = false}) =>
        OPageRunsPerWeek.basisFor(
          baselineWeeklyKm: km,
          useMiles: miles,
          recommended: 4,
          isRecommended: rec,
        );
    expect(b(20), contains('~20 km a week'));
    expect(b(20), contains('4 days steps you up'));
    expect(b(20, rec: false), 'Max recommends 4 days for your ~20 km a week.');
    expect(b(0), contains('goal and experience'));
    expect(b(0, rec: false), contains('Max recommends 4 days'));
    expect(b(16.1, miles: true), contains('~10 mi a week'));
  });

  testWidgets('hero shows the recommendation and the picker selects a day', (
    tester,
  ) async {
    int? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OPageRunsPerWeek(
            // 10K · intermediate · 20 km/week → 3 days recommended.
            runsPerWeek: 3,
            baselineWeeklyKm: 20,
            goal: '10k',
            experienceBridged: 'intermediate',
            onChanged: (n) => picked = n,
          ),
        ),
      ),
    );
    expect(find.text('RECOMMENDED'), findsOneWidget);
    expect(find.textContaining('days per week'), findsWidgets);
    expect(find.textContaining('~20 km a week'), findsOneWidget);
    await tester.tap(find.text('4').first);
    expect(picked, 4);
  });
}
