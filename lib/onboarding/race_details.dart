/// Rules for the "Upcoming race" race-details page, the first question of the
/// race funnel: distance, race date and an optional name. The athlete states
/// their race; nothing is looked up or guessed from a race list.
///
/// Date window, per distance:
///   * earliest = the distance's hard minimum runway
///     ([PlanRunway.minimumFor]: 5K 4, 10K 5, half 6, marathon 8 weeks). Below
///     it a plan cannot build fitness, so those dates are not offered at all.
///   * latest = [kRaceMaxWeeks] (20) weeks, the longest plan the engine
///     builds. A later race would get a plan that ends before race day.
library;

import 'plan_runway.dart';

/// Race-distance keys the page offers, in display order.
const List<String> kRaceDistances = ['5k', '10k', 'half_marathon', 'marathon'];

/// Longest runway the race funnel accepts, in weeks. Matches the engine's
/// 20-week plan cap (`RacePlanBuilder`, `PlanConfigState.deriveDurationWeeks`).
const int kRaceMaxWeeks = 20;

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Earliest race date offered for [goal], counted from [today].
DateTime earliestRaceDate(String goal, DateTime today) =>
    _day(today).add(Duration(days: PlanRunway.minimumFor(goal) * 7));

/// Latest race date offered for any distance, counted from [today].
DateTime latestRaceDate(DateTime today) =>
    _day(today).add(const Duration(days: kRaceMaxWeeks * 7));

/// Whether [date] falls inside [goal]'s window.
bool raceDateInWindow(String goal, DateTime date, DateTime today) {
  final d = _day(date);
  return !d.isBefore(earliestRaceDate(goal, today)) &&
      !d.isAfter(latestRaceDate(today));
}

/// Whole weeks from [today] to [date].
int weeksAway(DateTime date, DateTime today) =>
    _day(date).difference(_day(today)).inDays ~/ 7;

/// Display label for a race-distance key: '5K', '10K', 'Half Marathon',
/// 'Marathon'.
String raceDistanceLabel(String goal) => switch (goal) {
  '10k' => '10K',
  'half_marathon' => 'Half Marathon',
  'marathon' => 'Marathon',
  _ => '5K',
};

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// The name used when the athlete leaves it blank, from month + distance:
/// "March Half Marathon", "June 10K", "December Marathon".
String defaultRaceName(String goal, DateTime date) =>
    '${_monthNames[date.month - 1]} ${raceDistanceLabel(goal)}';

/// The race's display name: the athlete's own, trimmed, or the default.
String resolvedRaceName(String? typed, String goal, DateTime date) {
  final t = typed?.trim() ?? '';
  return t.isNotEmpty ? t : defaultRaceName(goal, date);
}

/// "18 weeks away. We'll build an 18-week plan." under the date field.
String raceDateSummary(DateTime date, DateTime today) {
  final w = weeksAway(date, today);
  final article = (w == 8 || w == 11 || w == 18) ? 'an' : 'a';
  return '$w weeks away. We\'ll build $article $w-week plan to get you there.';
}

/// Why a date was cleared after a distance change, or null if it still fits.
String? dateClearedNotice(String goal, DateTime? date, DateTime today) {
  if (date == null || raceDateInWindow(goal, date, today)) return null;
  final min = PlanRunway.minimumFor(goal);
  final label = PlanRunway.labelFor(goal);
  return 'A $label needs at least $min weeks of training. Pick a later date.';
}
