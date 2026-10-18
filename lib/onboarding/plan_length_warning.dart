/// Short-plan warnings for the plan-start page — the last choice before the
/// reveal and the plan build. Each says *why* the window is short and gives a
/// recommended minimum, so the athlete can go back or continue knowingly.
/// Warnings never block: they inform, the athlete decides.
///
/// Three cases:
///   * a race build shorter than the distance's recommended runway
///     ([PlanRunway.regime] == short),
///   * an open-goal block (General fitness / Run faster / Intro) shorter than
///     that goal's recommended length,
///   * a racer's target time that needs far more VDOT gain than the plan
///     length typically delivers.
library;

import 'dart:math';

import '../engines/core/vdot_calculator.dart'
    show secondsForVdot, vdotRawFromPerformance;
import '../engines/plan/run_faster_targets.dart' show kRunFasterGoalKey;
import '../engines/plan/walk_run_program.dart' show kIntroGoalKey;
import 'general_fitness.dart' show kGeneralFitnessGoal;
import 'open_goals.dart';
import 'plan_runway.dart';

enum PlanLengthWarningKind { shortRaceBuild, shortOpenBlock, ambitiousTarget }

class PlanLengthWarning {
  final PlanLengthWarningKind kind;
  final String title;
  final String body;

  /// Recommended minimum length in weeks — also stated in [body].
  final int recommendedWeeks;

  const PlanLengthWarning({
    required this.kind,
    required this.title,
    required this.body,
    required this.recommendedWeeks,
  });
}

/// VDOT points a typical athlete gains over a 12-week block, by bridged
/// experience. Shared with the welcome page's finish projection.
const Map<String, double> kVdotGainPer12Weeks = {
  'beginner': 3.0,
  'intermediate': 2.0,
  'advanced': 1.0,
};

/// A target counts as ambitious when it needs more than this multiple of the
/// typical gain for the plan length ...
const double kAmbitiousGainMultiple = 2.0;

/// ... and more than this many VDOT points in absolute terms (a 1-point gap is
/// within day-to-day noise and never worth a warning).
const double kAmbitiousMinGap = 2.0;

/// Race build shorter than the distance wants. Null when the runway is fine.
PlanLengthWarning? raceRunwayWarning(PlanRunway runway, String goal) {
  final summary = runway.warningFor(goal);
  if (summary == null) return null;
  final label = PlanRunway.labelFor(goal);
  final belowMinimum = runway.isShortNotice;
  return PlanLengthWarning(
    kind: PlanLengthWarningKind.shortRaceBuild,
    title: 'Short build for a $label',
    body:
        'Mileage has to rise gradually, and you still need easier weeks to '
        'taper before race day. With ${runway.weeksAvailable} weeks, Max '
        'shortens every phase: a quicker ramp and less time at peak '
        'volume.'
        '${belowMinimum ? ' Under ${runway.minimumWeeks} weeks there is not '
                  'enough time to build new fitness, so the plan mainly '
                  'sharpens what you already have.' : ''}'
        '\n\n$summary',
    recommendedWeeks: runway.recommendedWeeks,
  );
}

/// Open-goal block shorter than the goal's recommended length. Null when
/// [weeks] is null (nothing picked yet) or long enough.
PlanLengthWarning? openBlockWarning(OpenGoal goal, int? weeks) {
  if (weeks == null || weeks >= goal.recommendedWeeks) return null;
  final rec = goal.recommendedWeeks;
  final (title, reason) = switch (goal.key) {
    kIntroGoalKey => (
      'Short walk/run plan',
      '$weeks weeks is not enough to build safely to 30 minutes of running '
          'from walk/run. This plan stops at 8-minute runs with short walks. '
          'Moving up faster raises the risk of shin and knee niggles for new '
          'runners.',
    ),
    kRunFasterGoalKey => (
      'Short speed block',
      '$weeks weeks leaves 2 base weeks and about '
          '${_fullBuildWeeks(weeks)} full speed weeks once the easier cutback '
          'weeks are taken out. Speed work takes a few weeks to absorb, so '
          'expect smaller gains.',
    ),
    kGeneralFitnessGoal => (
      'Short fitness block',
      'Aerobic fitness builds slowly, and much of the gain comes after the '
          'first 6 to 8 weeks of steady running. $weeks weeks is a good '
          'start, but expect a smaller change.',
    ),
    _ => (
      'Short block',
      '$weeks weeks is shorter than this plan is designed for.',
    ),
  };
  return PlanLengthWarning(
    kind: PlanLengthWarningKind.shortOpenBlock,
    title: title,
    body: '$reason\n\nRecommended: at least $rec weeks.',
    recommendedWeeks: rec,
  );
}

/// Run-faster weeks after the 2 base weeks that are full build weeks, i.e. not
/// a 3:1 cutback (every 4th week).
int _fullBuildWeeks(int weeks) {
  var n = 0;
  for (var w = 3; w <= weeks; w++) {
    if (w % 4 != 0) n++;
  }
  return n;
}

/// A racer's target time ('pr' time-to-beat or 'target_time') that needs far
/// more fitness gain than [weeks] typically delivers. Null when there is no
/// target, the current fitness is only a placeholder (provisional), or the
/// target is within reach.
PlanLengthWarning? targetGapWarning({
  required String goal,
  required int? targetSec,
  required int currentVdot,
  required bool currentVdotProvisional,
  required String experienceBridged,
  required int weeks,
}) {
  final goalKm = _goalKm(goal);
  if (targetSec == null || targetSec <= 0 || goalKm == null) return null;
  if (currentVdotProvisional || weeks <= 0) return null;

  final targetVdot = vdotRawFromPerformance(
    timeSeconds: targetSec.toDouble(),
    distanceKm: goalKm,
  );
  if (targetVdot == null) return null;

  final required = targetVdot - currentVdot;
  final gainPer12 = kVdotGainPer12Weeks[experienceBridged] ?? 2.0;
  final typical = gainPer12 * weeks / 12;
  final ceiling = max(kAmbitiousMinGap, kAmbitiousGainMultiple * typical);
  if (required <= ceiling) return null;

  final recWeeks = (required * 12 / (kAmbitiousGainMultiple * gainPer12))
      .ceil();
  final realistic = secondsForVdot(currentVdot + ceiling, goalKm);
  final now = secondsForVdot(currentVdot.toDouble(), goalKm);
  final label = PlanRunway.labelFor(goal);

  final advice = recWeeks > 20
      ? 'That is more than one training block away. Aim for about '
            '${_fmt(realistic)} on this plan, then build on it.'
      : 'Recommended: allow at least $recWeeks weeks, or aim for about '
            '${_fmt(realistic)} on this plan.';

  return PlanLengthWarning(
    kind: PlanLengthWarningKind.ambitiousTarget,
    title: 'Ambitious target for $weeks weeks',
    body:
        'Your current fitness points to about ${_fmt(now)} for a $label. '
        '${_fmt(targetSec)} needs roughly ${required.toStringAsFixed(1)} more '
        'vDOT, and a $weeks-week plan usually adds about '
        '${typical.toStringAsFixed(1)}. Chasing the gap means training paces '
        'that are faster than your body is ready for.\n\n$advice',
    recommendedWeeks: min(recWeeks, 20),
  );
}

double? _goalKm(String goal) => switch (goal) {
  '5k' => 5.0,
  '10k' => 10.0,
  'half_marathon' => 21.0975,
  'marathon' => 42.195,
  _ => null,
};

String _fmt(int totalSec) {
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}
