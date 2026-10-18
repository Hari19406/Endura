/// Which goal-page row to tag "Suggested next" on a re-plan (Home → "Start
/// your next plan"), from the plan that just finished.
///
/// A re-plan opens on the goal page like a first run, so the athlete can pick
/// any goal type. Before 2026-10 it opened on the race page, which forced every
/// Intro graduate, General-fitness and Run-faster athlete into a race.
library;

import 'general_fitness.dart' show kGeneralFitnessGoal;
import '../engines/plan/run_faster_targets.dart' show kRunFasterGoalKey;
import '../engines/plan/walk_run_program.dart' show kIntroGoalKey;

/// The goal page's selectable rows.
enum GoalOption {
  upcomingRace,
  first5k,
  first10k,
  firstHalf,
  firstMarathon,
  generalFitness,
  runFaster,
  intro,
}

const _raceKeys = {'5k', '10k', 'half_marathon', 'marathon'};

/// The natural next step after a plan for [goalRace] (the saved `goal_race`)
/// ends. Null when there is nothing sensible to suggest (unknown key).
///
///   Intro to running      → First 5K (they can now run 30 minutes)
///   First 5K/10K/half/M   → Upcoming race (they have finished the distance)
///   General fitness       → General fitness (another block)
///   Run faster            → Run faster (another speed block, retested)
///   A race                → Upcoming race
GoalOption? suggestedNextGoal(String? goalRace) {
  if (goalRace == kIntroGoalKey) return GoalOption.first5k;
  if (goalRace == kGeneralFitnessGoal) return GoalOption.generalFitness;
  if (goalRace == kRunFasterGoalKey) return GoalOption.runFaster;
  if (_raceKeys.contains(goalRace)) return GoalOption.upcomingRace;
  return null;
}
