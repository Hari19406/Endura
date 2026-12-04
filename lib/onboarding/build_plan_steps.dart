/// The lines the "building your plan" screen checks off. Each one is built
/// from the athlete's own answers and the projected plan, so the screen shows
/// the real work instead of generic "Analysing your profile..." filler.
library;

import '../engines/core/pace_table.dart';
import '../models/training_phase.dart';
import '../utils/unit_utils.dart';
import 'plan_reveal_data.dart';
import 'run_capability.dart';

/// Always the last step. The build screen holds it active until the real
/// save finishes, so the screen never sits at "done" while still working.
const kSavePlanStep = 'Saving your plan';

/// Headline above the steps: names the race when there is one.
String buildPlanHeadline(OnboardingAnswers a) =>
    a.isRace ? 'Building your ${a.raceName} plan' : 'Building your plan';

List<String> buildPlanSteps(
  OnboardingAnswers a,
  PlanProjection? p, {
  required bool useMiles,
  int? tunedRunsPerWeek,
  double? tunedMinWeeklyKm,
  double? tunedPeakWeeklyKm,
  bool gradualStart = false,
}) {
  final unit = UnitUtils.unitLabel(useMiles);
  final runs = tunedRunsPerWeek ?? a.runsPerWeek;
  final weeks = p?.weeks.length ?? a.planWeeks;

  return [
    _fitnessStep(a, useMiles),

    a.isRace
        ? 'Counting back $weeks weeks from ${_dayMonth(a.raceDate)}'
        : 'Laying out $weeks weeks from ${_dayMonth(a.startDate)}',

    a.isIntro
        ? 'Fitting $runs walk/run sessions into your week'
        : a.longRunDayIndex == null
        ? 'Fitting $runs runs into your week'
        : 'Fitting $runs runs a week, long runs on ${_dayPlural(a.longRunDayIndex!)}',

    if (!a.isIntro && p != null)
      _volumeStep(
        // Week 1, not the lowest week: that's usually race week after the taper.
        tunedMinWeeklyKm ?? p.weeks.first.effectiveKm,
        tunedPeakWeeklyKm ?? p.peakWeeklyKm,
        p.weeks.where((w) => w.isCutback).length,
        unit,
        useMiles,
      ),

    if (gradualStart && !a.isIntro) 'Easing you in over the first 4 weeks',

    if (p != null && p.weeks.any((w) => w.phase == TrainingPhase.taper))
      'Tapering the last ${_taperWeeks(p)} so you arrive fresh',

    kSavePlanStep,
  ];
}

String _fitnessStep(OnboardingAnswers a, bool useMiles) {
  if (a.isIntro) return 'Starting you on walk/run intervals';

  final easy = PaceTable(a.vdot).resolve(PaceZone.aerobicEasy);
  final pace = _paceWindow(easy, useMiles);

  // A real time the athlete entered — name it, so they see where it came from.
  if (a.currentTimeSec > 0) {
    return 'Setting your easy pace at $pace from your '
        '${_hms(a.currentTimeSec)} ${_distanceLabel(a.paceDistance)}';
  }
  final capability = RunCapability.fromKey(a.runCapability);
  if (capability != null) {
    return 'Starting from what you can run now, easy pace around $pace';
  }
  // Earned from logged runs (re-plan) rather than a placeholder time.
  if (!a.vdotProvisional) {
    return 'Setting your easy pace at $pace from your recent training';
  }
  return 'Starting your paces gently, they sharpen after your first runs';
}

String _volumeStep(
  double minKm,
  double peakKm,
  int cutbacks,
  String unit,
  bool useMiles,
) {
  final lo = UnitUtils.displayDistance(minKm, useMiles).round();
  final hi = UnitUtils.displayDistance(peakKm, useMiles).round();
  final build = lo == hi
      ? 'Holding around $hi $unit a week'
      : 'Building from $lo to $hi $unit a week';
  if (cutbacks == 0) return build;
  return '$build, with $cutbacks lighter '
      '${cutbacks == 1 ? 'week' : 'weeks'} to recover';
}

String _taperWeeks(PlanProjection p) {
  final n = p.weeks.where((w) => w.phase == TrainingPhase.taper).length;
  return n == 1 ? 'week' : '$n weeks';
}

/// "6:05–6:40/km" (or /mi), rounded to 5 s like the receipt's pace windows.
String _paceWindow(ResolvedPace pace, bool useMiles) {
  String f(int s) => UnitUtils.formatSeconds(
    UnitUtils.displayPaceSeconds((s / 5).round() * 5.0, useMiles).round(),
  );
  final lo = f(pace.minSecondsPerKm), hi = f(pace.maxSecondsPerKm);
  final per = UnitUtils.perUnitLabel(useMiles);
  return lo == hi ? '$lo$per' : '$lo–$hi$per';
}

String _hms(int sec) {
  final h = sec ~/ 3600, m = (sec % 3600) ~/ 60, s = sec % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

String _distanceLabel(String paceDistance) => switch (paceDistance) {
  '10k' => '10K',
  'half' => 'half',
  'marathon' => 'marathon',
  _ => '5K',
};

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _dayMonth(DateTime d) => '${d.day} ${_months[d.month - 1]}';

const _dayPlurals = [
  'Mondays',
  'Tuesdays',
  'Wednesdays',
  'Thursdays',
  'Fridays',
  'Saturdays',
  'Sundays',
];

String _dayPlural(int index) => _dayPlurals[index.clamp(0, 6)];
