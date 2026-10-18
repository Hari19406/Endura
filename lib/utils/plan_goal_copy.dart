/// User-facing copy that depends on what kind of goal the plan is built around.
///
/// Three kinds share the same plan engine but must read differently:
///   * **race** — a real race picked from the list or entered manually. Keeps
///     the original "N days to 5K" / "Race day — 5K!" copy.
///   * **first-timer** — "Train for your first …": no real race; the plan ends
///     on a synthetic date (start + plan weeks). Reads "N days to your first
///     5K" / "Today's the day: your first 5K!".
///   * **fitness** — an open-ended goal with no race and no race day at all
///     (General fitness, Run faster, Intro to running), so no countdown is
///     shown.
///
/// Pure Dart (no Flutter, no prefs) so it is unit tested directly.
library;

enum PlanGoalKind { race, firstTimer, fitness }

/// Classifies the active plan from the prefs onboarding already writes:
/// `goal_race`, `is_first_time_runner` and `race_id`. A first-timer has no
/// `race_id` (onboarding removes it); requiring both keeps a racer with a
/// listed race on the racer copy even if a stale flag survived.
PlanGoalKind planGoalKindFor({
  required String? goalRace,
  required bool isFirstTimeRunner,
  required bool hasRaceId,
}) {
  if (isOpenEndedGoal(goalRace)) return PlanGoalKind.fitness;
  if (isFirstTimeRunner && !hasRaceId) return PlanGoalKind.firstTimer;
  return PlanGoalKind.race;
}

/// `goal_race` keys of the open-ended (no race, no race day) goals.
const Set<String> kOpenEndedGoalKeys = {'fitness', 'run_faster', 'intro'};

/// True for General fitness, Run faster and Intro to running.
bool isOpenEndedGoal(String? goalRace) =>
    goalRace != null && kOpenEndedGoalKeys.contains(goalRace);

/// Display label for a `goal_race` key ("5K", "Half Marathon", …).
String goalDisplayLabel(String goalRace) => switch (goalRace) {
  '10k' => '10K',
  'half_marathon' => 'Half Marathon',
  'marathon' => 'Marathon',
  'fitness' => 'General fitness',
  'run_faster' => 'Run faster',
  'intro' => 'Intro to running',
  _ => '5K',
};

/// Whole calendar days from [now] to [target] (both reduced to their date), so
/// a midnight race date reads "1 day" all of the day before and "0" on the day
/// itself — independent of the time of day.
int calendarDaysUntil(DateTime target, DateTime now) {
  final t = DateTime.utc(target.year, target.month, target.day);
  final n = DateTime.utc(now.year, now.month, now.day);
  return t.difference(n).inDays;
}

/// Countdown phrase for the Home header, or null when nothing should be shown
/// (a fitness plan, or a date already in the past).
String? goalCountdownText({
  required PlanGoalKind kind,
  required int daysToGo,
  required String goalLabel,
}) {
  if (kind == PlanGoalKind.fitness || daysToGo < 0) return null;
  if (kind == PlanGoalKind.firstTimer) {
    return switch (daysToGo) {
      0 => "Today's the day: your first $goalLabel!",
      1 => '1 day to your first $goalLabel',
      _ => '$daysToGo days to your first $goalLabel',
    };
  }
  return switch (daysToGo) {
    0 => 'Race day — $goalLabel!',
    1 => '1 day to $goalLabel',
    _ => '$daysToGo days to $goalLabel',
  };
}

/// "Saturday, Sep 19 • 56 days to 10K". [dateLabel] is the already-formatted
/// date; it is returned alone when there is no countdown to show.
String homeHeaderSubtitle({
  required String dateLabel,
  required DateTime now,
  required DateTime? goalDate,
  required PlanGoalKind kind,
  required String goalLabel,
}) {
  if (goalDate == null) return dateLabel;
  final countdown = goalCountdownText(
    kind: kind,
    daysToGo: calendarDaysUntil(goalDate, now),
    goalLabel: goalLabel,
  );
  return countdown == null ? dateLabel : '$dateLabel • $countdown';
}

/// "your first 5K" for a first-timer, "race day" otherwise — the noun used in
/// coach copy that refers to the end of the plan.
String goalDayNoun(PlanGoalKind kind, String goalLabel) =>
    kind == PlanGoalKind.firstTimer ? 'your first $goalLabel' : 'race day';
