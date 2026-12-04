/// The build screen's checklist must come from the athlete's own answers —
/// their time, race date, long-run day — and always end on the real save.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/build_plan_steps.dart';
import 'package:run_app/onboarding/plan_reveal_data.dart';

OnboardingAnswers _answers({
  String goal = 'half_marathon',
  String? raceName = 'March Half Marathon',
  int currentTimeSec = 28 * 60 + 30,
  bool vdotProvisional = false,
  bool isFirstTimer = false,
  String? runCapability,
}) => OnboardingAnswers(
  goal: goal,
  raceName: raceName,
  raceDate: DateTime(2027, 3, 14),
  experienceRaw: 'regular',
  experienceBridged: 'intermediate',
  raceGoalRaw: 'finish',
  baselineWeeklyKm: 25,
  runsPerWeek: 4,
  selectedDays: const [1, 3, 5, 6],
  longRunDayIndex: 5,
  paceDistance: '5k',
  paceDistanceKm: 5,
  currentTimeSec: currentTimeSec,
  startDate: DateTime(2026, 11, 9),
  planWeeks: 18,
  vdot: 40,
  vdotProvisional: vdotProvisional,
  isFirstTimer: isFirstTimer,
  runCapability: runCapability,
);

void main() {
  test('a race plan names the time, race date and long-run day', () {
    final a = _answers();
    final steps = buildPlanSteps(a, PlanProjection.build(a), useMiles: false);

    expect(steps.first, contains('from your 28:30 5K'));
    expect(steps.first, contains('/km'));
    expect(steps, contains(startsWith('Counting back')));
    expect(steps.any((s) => s.contains('14 Mar')), isTrue);
    expect(steps, contains('Fitting 4 runs a week, long runs on Saturdays'));
    expect(steps, contains(startsWith('Building from')));
    expect(steps.any((s) => s.startsWith('Tapering')), isTrue);
    expect(steps.last, kSavePlanStep);
    expect(buildPlanHeadline(a), 'Building your March Half Marathon plan');
  });

  test('no entered time never claims one', () {
    final a = _answers(currentTimeSec: 0, vdotProvisional: true);
    final steps = buildPlanSteps(a, null, useMiles: false);

    expect(steps.first, isNot(contains('from your')));
    expect(steps.first, startsWith('Starting your paces gently'));
  });

  test('miles users see paces and distances in miles', () {
    final a = _answers();
    final steps = buildPlanSteps(a, PlanProjection.build(a), useMiles: true);

    expect(steps.first, contains('/mi'));
    expect(
      steps.firstWhere((s) => s.startsWith('Building from')),
      contains('mi a week'),
    );
  });

  test('tuned values override the projection', () {
    final a = _answers();
    final steps = buildPlanSteps(
      a,
      PlanProjection.build(a),
      useMiles: false,
      tunedRunsPerWeek: 5,
      tunedMinWeeklyKm: 30,
      tunedPeakWeeklyKm: 50,
      gradualStart: true,
    );

    expect(steps, contains('Fitting 5 runs a week, long runs on Saturdays'));
    expect(
      steps.firstWhere((s) => s.startsWith('Building from')),
      startsWith('Building from 30 to 50 km a week'),
    );
    expect(steps, contains('Easing you in over the first 4 weeks'));
  });

  test('volume builds from week 1, not the lighter taper at the end', () {
    final a = _answers();
    final p = PlanProjection.build(a);
    final step = buildPlanSteps(
      a,
      p,
      useMiles: false,
    ).firstWhere((s) => s.startsWith('Building from'));

    expect(
      step,
      startsWith(
        'Building from ${p.weeks.first.effectiveKm.round()} to '
        '${p.peakWeeklyKm.round()} km a week',
      ),
    );
  });

  test('without a projection it still ends on the save step', () {
    final a = _answers(raceName: null);
    final steps = buildPlanSteps(a, null, useMiles: false);

    expect(steps.any((s) => s.startsWith('Building from')), isFalse);
    expect(steps, contains(startsWith('Laying out 18 weeks')));
    expect(steps.last, kSavePlanStep);
    expect(buildPlanHeadline(a), 'Building your plan');
  });
}
