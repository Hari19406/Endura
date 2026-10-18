/// General fitness — the open-ended goal on the onboarding goal page.
///
/// No race and no race date: the athlete picks a block length instead, and the
/// plan is mostly easy running with a weekly long run and at most one
/// controlled threshold session a week. There is no taper and no race day at
/// the end. Volume is sized like a 10K block
/// (`PlanGoalType.fitness.volumeReferenceDistance`).
///
/// Everything keys off [kGeneralFitnessGoal] (`PlanGoalType.fitness.goalRaceKey`)
/// so race plans are untouched.
library;

/// The `goal_race` key for a general-fitness plan. Persisted — never rename.
const String kGeneralFitnessGoal = 'fitness';

/// Block lengths offered on the plan-start page (all inside the engine's
/// 3–20 week window).
const List<int> kGeneralFitnessPlanWeeks = [8, 12, 16];

/// The length the plan-start page labels as recommended.
const int kGeneralFitnessRecommendedWeeks = 12;

bool isGeneralFitnessGoal(String? goal) => goal == kGeneralFitnessGoal;

/// One-line label under each length option on the plan-start page.
String generalFitnessLengthVerdict(int weeks) => switch (weeks) {
  kGeneralFitnessRecommendedWeeks => 'Recommended: a full aerobic block',
  < kGeneralFitnessRecommendedWeeks => 'A short block to build the habit',
  _ => 'A longer build with more room to grow',
};
