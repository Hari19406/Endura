/// Run faster: the speed/performance goal for experienced runners with no
/// race date (goal key [kRunFasterGoalKey]).
///
/// Engine shape (see RacePlanBuilder): weeks 1–2 are base (one tempo), then
/// every week is build with two quality sessions: Q1 tempo (threshold) and Q2
/// intervals (VO2max), with the usual 3:1 cutback weeks (one quality) and no
/// peak or taper. Volume is sized like a 10K block. The WeekTarget carries
/// [kRunFasterQualitySessions] as a quality-count override so Q2 is also
/// booked on 4-day weeks; the intent layer still keeps beginners on
/// threshold-only work.
///
/// Every session pace comes from the VDOT of the athlete's baseline time,
/// which the Run-faster funnel requires. [RunFasterTargets.forVdot] is the
/// tempo / interval pace pair the plan will prescribe for that VDOT.
///
/// Pure Dart: no Flutter, no I/O.
library;

import '../core/pace_table.dart';

/// The `goal_race` key for a Run-faster plan. Persisted. Never rename.
const String kRunFasterGoalKey = 'run_faster';

bool isRunFasterGoal(String? goalRace) => goalRace == kRunFasterGoalKey;

/// Quality sessions per build week (Q1 tempo + Q2 intervals).
const int kRunFasterQualitySessions = 2;

/// Base weeks at the start of the block (one tempo a week) before the
/// two-quality build begins.
const int kRunFasterBaseWeeks = 2;

/// Plan lengths offered on the plan-start page.
const List<int> kRunFasterPlanWeeks = [8, 12, 16];

/// The length the plan-start page labels as recommended.
const int kRunFasterRecommendedWeeks = 12;

/// Tempo (Q1) and interval (Q2) pace bands, sec/km, for one VDOT.
class RunFasterTargets {
  final int vdot;

  /// Q1 tempo: Daniels T pace (the `tempo` zone).
  final ResolvedPace tempo;

  /// Q2 intervals: Daniels I pace (the `vo2Intervals` zone).
  final ResolvedPace interval;

  const RunFasterTargets._({
    required this.vdot,
    required this.tempo,
    required this.interval,
  });

  /// Paces for [vdot], clamped to the engine's global 30–85 range (Run faster
  /// does not lower the floor; only the Intro program does).
  factory RunFasterTargets.forVdot(
    int vdot, {
    int tempoOffset = 0,
    int speedOffset = 0,
  }) {
    final v = vdot.clamp(30, 85);
    final table = PaceTable(
      v,
      tempoOffset: tempoOffset,
      speedOffset: speedOffset,
    );
    return RunFasterTargets._(
      vdot: v,
      tempo: table.resolve(PaceZone.tempo),
      interval: table.resolve(PaceZone.vo2Intervals),
    );
  }
}
