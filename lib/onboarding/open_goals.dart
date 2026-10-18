/// Open-ended goals on the onboarding goal page: General fitness, Run faster
/// and Intro to running. None has a race or a race date; the athlete picks a
/// block length on the plan-start page instead.
///
/// One spec per goal so the plan-start page, experience title and welcome
/// card read the right copy without a three-way `if` at every call site. The
/// General-fitness copy is the exact copy that shipped with that funnel.
library;

import '../engines/plan/run_faster_targets.dart';
import '../engines/plan/walk_run_program.dart';
import 'general_fitness.dart';

class OpenGoal {
  /// Persisted `goal_race` key.
  final String key;

  /// Block lengths offered on the plan-start page (all within 3–20 weeks).
  final List<int> planWeeks;
  final int recommendedWeeks;

  /// One-line verdict under each length option.
  final String Function(int weeks) lengthVerdict;

  /// Plan-start page subtitle.
  final String planStartSubtitle;

  /// Welcome card head: big title + one line under it.
  final String welcomeTitle;
  final String welcomeSub;

  /// Welcome line under the greeting.
  final String lockedInLine;

  const OpenGoal._({
    required this.key,
    required this.planWeeks,
    required this.recommendedWeeks,
    required this.lengthVerdict,
    required this.planStartSubtitle,
    required this.welcomeTitle,
    required this.welcomeSub,
    required this.lockedInLine,
  });

  static const fitness = OpenGoal._(
    key: kGeneralFitnessGoal,
    planWeeks: kGeneralFitnessPlanWeeks,
    recommendedWeeks: kGeneralFitnessRecommendedWeeks,
    lengthVerdict: generalFitnessLengthVerdict,
    planStartSubtitle:
        'No race to peak for. Pick how long this block runs — you can start '
        'a new one when it ends.',
    welcomeTitle: 'Build your\naerobic fitness',
    welcomeSub: 'Mostly easy runs, a weekly long run and one steady session.',
    lockedInLine: 'Your fitness plan is locked in.\nMax is ready when you are.',
  );

  static const runFaster = OpenGoal._(
    key: kRunFasterGoalKey,
    planWeeks: kRunFasterPlanWeeks,
    recommendedWeeks: kRunFasterRecommendedWeeks,
    lengthVerdict: runFasterLengthVerdict,
    planStartSubtitle:
        'No race date. Pick how long this speed block runs — you can retest '
        'and start a new one when it ends.',
    welcomeTitle: 'Get faster',
    welcomeSub:
        'A tempo run and an interval session most weeks, paced from your '
        'time, plus easy runs and a long run.',
    lockedInLine: 'Your speed plan is locked in.\nMax is ready when you are.',
  );

  static const intro = OpenGoal._(
    key: kIntroGoalKey,
    planWeeks: kIntroPlanWeeks,
    recommendedWeeks: kIntroRecommendedWeeks,
    lengthVerdict: introLengthVerdict,
    planStartSubtitle:
        'Three walk/run sessions a week. Each week the runs get a little '
        'longer and the walks a little shorter.',
    welcomeTitle: 'Start\nrunning',
    welcomeSub:
        'Walk/run sessions three times a week, building to 30 minutes of '
        'running.',
    lockedInLine:
        'Your walk/run plan is locked in.\nMax is ready when you are.',
  );

  static const all = [fitness, runFaster, intro];
}

/// The open-ended goal for [goal], or null for a race goal.
OpenGoal? openGoalFor(String? goal) {
  for (final g in OpenGoal.all) {
    if (g.key == goal) return g;
  }
  return null;
}

bool isOpenGoal(String? goal) => openGoalFor(goal) != null;

String runFasterLengthVerdict(int weeks) => switch (weeks) {
  kRunFasterRecommendedWeeks => 'Recommended: room to see real gains',
  < kRunFasterRecommendedWeeks => 'A short, sharp speed block',
  _ => 'A longer block with more build weeks',
};

String introLengthVerdict(int weeks) => switch (weeks) {
  kIntroRecommendedWeeks => 'Recommended: ends with 30 minutes of running',
  < kIntroRecommendedWeeks => 'Ends with 8-minute runs and short walks',
  _ => 'A gentler pace to 30 minutes of running',
};
