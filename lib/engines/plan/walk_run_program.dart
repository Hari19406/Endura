/// Walk/run program: the "Intro to running" plan (goal key [kIntroGoalKey]).
///
/// An absolute beginner can't run continuously yet, so every session is time
/// based: a brisk-walk warm-up, N × (gentle jog, brisk walk), a brisk-walk
/// cool-down. The run segments get longer and the walks shorter week by week
/// until the last stage is 30 minutes of continuous easy running.
///
/// Everything here is gated on [kIntroGoalKey]. Race, General-fitness and
/// Run-faster plans never reach this file, so their output is unchanged.
///
/// **VDOT below the global floor.** The engine-wide VDOT floor is 30
/// (`vdotFromPr`, `pacesFor`, `PlanMaterializer`, `EngineRuntime` all clamp to
/// 30–85) and stays that way. An absolute beginner's jog is slower than a
/// VDOT-30 easy pace, so [IntroPacing] extrapolates the easy band down to
/// [IntroPacing.minVdot] for this program only. It is used for the per-session
/// distance estimate and the pace hint on the jog segments, which are effort
/// based (RPE-only) anyway.
///
/// **Representation.** A walk/run is one main [ResolvedBlock] with
/// `durationSeconds` = run segment, `reps` = cycles and `recoverySeconds` =
/// walk segment, the same shape hill repeats already use, so the existing
/// step timeline, in-run step HUD, duration-based compliance matching and JSON
/// persistence all work unchanged. The block's `distanceKm` is the estimated
/// ground covered per cycle (jog + walk), because recovery distance is never
/// counted anywhere else and the walking is real distance on the GPS track.
///
/// Pure Dart: no Flutter, no I/O.
library;

import 'dart:math' as math;

import '../../models/training_phase.dart';
import '../config/workout_template_library.dart';
import '../core/vdot_table.dart' show kVdotTable;
import 'week_resolver.dart' show DaySlot, SlotType, WeekResolution;

/// The `goal_race` key for an Intro-to-running plan. Persisted. Never rename.
const String kIntroGoalKey = 'intro';

bool isIntroGoal(String? goalRace) => goalRace == kIntroGoalKey;

/// Template id stamped on every walk/run workout. Not in [WorkoutLibrary]: the
/// session is generated here, never picked by the race-plan resolver.
const String kWalkRunTemplateId = 'walk_run';

/// Label on the main jog/walk block (persisted in the block JSON). Display
/// code keys walk/run copy off it via [isWalkRunBlock].
const String kWalkRunBlockLabel = 'Run / walk';

/// Label on the warm-up / cool-down walking blocks.
const String kBriskWalkLabel = 'Brisk walk';

/// Label on the main block once the program reaches continuous running.
const String kContinuousRunLabel = 'Easy run';

/// Sessions per week the Intro funnel books (the classic walk/run rhythm: a
/// rest day between sessions).
const int kIntroRunsPerWeek = 3;

/// Upper bound on walk/run sessions a week. Extra training days (e.g. set in
/// Settings later) are left as rest so a new runner always has rest days.
const int kIntroMaxRunsPerWeek = 4;

/// Plan lengths offered on the plan-start page.
const List<int> kIntroPlanWeeks = [6, 10, 12];

/// The length the plan-start page labels as recommended: one stage per week,
/// ending on 30 minutes of continuous running.
const int kIntroRecommendedWeeks = 10;

/// Warm-up and cool-down walk length, seconds.
const int kWalkRunWarmupSeconds = 300;

/// True for the main jog/walk block of a walk/run session (reps > 1).
bool isWalkRunBlock(ResolvedBlock b) =>
    b.label == kWalkRunBlockLabel && b.type == BlockType.main;

/// True for a walk/run session.
bool isWalkRunWorkout(ResolvedWorkout w) => w.templateId == kWalkRunTemplateId;

/// "8 × 1 min" for a walk/run block (the stock display shows only the segment
/// length for time-based blocks). Null for any other block.
String? walkRunQuantityLabel(ResolvedBlock b) {
  if (!isWalkRunBlock(b) || b.durationSeconds == null) return null;
  final each = _clock(b.durationSeconds!);
  final reps = b.reps ?? 1;
  return reps > 1 ? '$reps × $each' : each;
}

/// "1:30 walk" for a walk/run block. Null for any other block.
String? walkRunWalkLabel(ResolvedBlock b) {
  if (!isWalkRunBlock(b) || b.recoverySeconds == null) return null;
  if ((b.reps ?? 1) <= 1) return null;
  return '${_clock(b.recoverySeconds!)} walk';
}

String _clock(int s) {
  if (s % 60 == 0) return '${s ~/ 60} min';
  final m = s ~/ 60;
  if (m == 0) return '${s}s';
  return '$m:${(s % 60).toString().padLeft(2, '0')}';
}

// ============================================================================
// STAGES
// ============================================================================

/// One step of the progression: [reps] × ([runSeconds] jog + [walkSeconds]
/// walk). The walk after the last jog is the cool-down, so a session has
/// `reps - 1` walk segments in its main block.
class WalkRunStage {
  final int runSeconds;
  final int walkSeconds;
  final int reps;

  const WalkRunStage({
    required this.runSeconds,
    required this.walkSeconds,
    required this.reps,
  });

  bool get isContinuous => reps <= 1 || walkSeconds <= 0;

  /// Total jogging in the session, seconds.
  int get totalRunSeconds => runSeconds * reps;

  /// Main-block length (jogs + the walks between them), seconds.
  int get mainSeconds =>
      runSeconds * reps + (isContinuous ? 0 : walkSeconds * (reps - 1));

  /// Walking seconds per running second (0 once continuous).
  double get walkToRunRatio => isContinuous ? 0 : walkSeconds / runSeconds;
}

/// The progression, gentlest first. The longest single run segment never gets
/// shorter and the walk-to-run ratio never grows, stage to stage. The last two
/// stages are continuous running (25, then 30 minutes).
const List<WalkRunStage> kWalkRunStages = [
  WalkRunStage(runSeconds: 60, walkSeconds: 90, reps: 8),
  WalkRunStage(runSeconds: 90, walkSeconds: 120, reps: 6),
  WalkRunStage(runSeconds: 120, walkSeconds: 120, reps: 6),
  WalkRunStage(runSeconds: 180, walkSeconds: 90, reps: 5),
  WalkRunStage(runSeconds: 300, walkSeconds: 150, reps: 4),
  WalkRunStage(runSeconds: 480, walkSeconds: 120, reps: 3),
  WalkRunStage(runSeconds: 600, walkSeconds: 90, reps: 3),
  WalkRunStage(runSeconds: 900, walkSeconds: 60, reps: 2),
  WalkRunStage(runSeconds: 1500, walkSeconds: 0, reps: 1),
  WalkRunStage(runSeconds: 1800, walkSeconds: 0, reps: 1),
];

// ============================================================================
// PACING BELOW THE GLOBAL VDOT FLOOR
// ============================================================================

/// Jog and walk pace estimates for the Intro program. The only place in the
/// engine that resolves a pace for a VDOT below 30.
class IntroPacing {
  IntroPacing._();

  /// Lowest VDOT the Intro program resolves. Below ~20 the extrapolated jog
  /// would be slower than [walkSecPerKm].
  static const int minVdot = 20;

  /// Starting VDOT assumed for an absolute beginner (jog ≈ 9:40 /km). There is
  /// no time to derive one from; the jog segments are effort based anyway.
  static const int startVdot = 25;

  /// The engine-wide floor. Unchanged; referenced here only to decide when a
  /// stored engine VDOT is real evidence rather than the floor placeholder.
  static const int globalFloor = 30;

  /// Brisk walk, ~5 km/h.
  static const int walkSecPerKm = 720;

  /// The VDOT the program paces from. Engine memory never stores less than
  /// [globalFloor], so a stored 30 means "nothing earned yet" and the
  /// beginner [startVdot] is used; anything above it was earned from runs.
  static int effectiveVdot(int engineVdot) =>
      engineVdot > globalFloor ? engineVdot.clamp(globalFloor, 85) : startVdot;

  /// Easy (jog) band for [vdot] as (faster, slower) sec/km. At 30 and above
  /// this is exactly the Daniels table; below 30 the VDOT-30 band is scaled by
  /// the ratio of Daniels velocities at ~62% of VO2max, so the curve is
  /// continuous at 30 and keeps slowing as VDOT drops.
  static (int, int) jogBand(int vdot) {
    final v = vdot.clamp(minVdot, 85);
    if (v >= globalFloor) return kVdotTable[v]!.ePaceSecPerKm;
    final e30 = kVdotTable[globalFloor]!.ePaceSecPerKm;
    final ratio = _velocity(globalFloor) / _velocity(v);
    return ((e30.$1 * ratio).round(), (e30.$2 * ratio).round());
  }

  /// Midpoint of [jogBand], sec/km.
  static int jogSecPerKm(int vdot) {
    final b = jogBand(vdot);
    return ((b.$1 + b.$2) / 2).round();
  }

  /// Daniels: VO2 = -4.60 + 0.182258·v + 0.000104·v², solved for v (m/min)
  /// at 62% of [vdot].
  static double _velocity(int vdot) {
    const a = 0.000104, b = 0.182258;
    final c = 4.60 + 0.62 * vdot;
    return (-b + math.sqrt(b * b + 4 * a * c)) / (2 * a);
  }
}

// ============================================================================
// PROGRAM
// ============================================================================

class WalkRunProgram {
  WalkRunProgram._();

  /// Stage index for [week] of a [totalWeeks]-week plan. Never advances more
  /// than one stage per week: a plan at least as long as the progression
  /// spreads the stages over its length (repeating some), a shorter plan
  /// takes one stage a week and simply ends earlier in the progression.
  static int stageIndexFor(int week, int totalWeeks) {
    final s = kWalkRunStages.length;
    final total = math.max(1, totalWeeks);
    final w = week.clamp(1, total);
    if (total >= s) return ((w - 1) * s ~/ total).clamp(0, s - 1);
    return (w - 1).clamp(0, s - 1);
  }

  static WalkRunStage stageFor(int week, int totalWeeks) =>
      kWalkRunStages[stageIndexFor(week, totalWeeks)];

  /// Estimated ground covered in one session of [stage] at [vdot] (an
  /// Intro-scope VDOT, see [IntroPacing]), km. Read off the generated
  /// workout itself so week totals always equal the sum of their sessions.
  static double sessionKm(WalkRunStage stage, int vdot) =>
      _r2(workoutFor(stage: stage, vdot: vdot).totalDistanceKm);

  /// The training days that actually get a session: all of them up to
  /// [kIntroMaxRunsPerWeek], otherwise an even spread of that many.
  static List<int> sessionDays(List<int> trainingDayIndices) {
    final sorted = trainingDayIndices.toSet().toList()..sort();
    if (sorted.length <= kIntroMaxRunsPerWeek) return sorted;
    final n = sorted.length;
    return [
      for (var i = 0; i < kIntroMaxRunsPerWeek; i++)
        sorted[(i * n / kIntroMaxRunsPerWeek).floor()],
    ];
  }

  /// One walk/run session for [stage]. [vdot] is an Intro-scope VDOT.
  static ResolvedWorkout workoutFor({
    required WalkRunStage stage,
    required int vdot,
    TrainingPhase phase = TrainingPhase.base,
  }) {
    final jogBand = IntroPacing.jogBand(vdot);
    final jog = IntroPacing.jogSecPerKm(vdot);
    const walk = IntroPacing.walkSecPerKm;

    ResolvedBlock walkBlock(BlockType type) => ResolvedBlock(
      type: type,
      distanceKm: _r2(kWalkRunWarmupSeconds / walk),
      durationSeconds: kWalkRunWarmupSeconds,
      paceMinSecondsPerKm: walk - 60,
      paceMaxSecondsPerKm: walk + 60,
      isRpeOnly: true,
      label: kBriskWalkLabel,
    );

    final ResolvedBlock main;
    if (stage.isContinuous) {
      main = ResolvedBlock(
        type: BlockType.main,
        distanceKm: _r2(stage.runSeconds / jog),
        durationSeconds: stage.runSeconds,
        paceMinSecondsPerKm: jogBand.$1,
        paceMaxSecondsPerKm: jogBand.$2,
        isRpeOnly: true,
        label: kContinuousRunLabel,
      );
    } else {
      // Ground per cycle, spread evenly so reps × distanceKm is the main
      // block's whole estimate (jogs + the reps-1 walks between them).
      final mainKm =
          stage.totalRunSeconds / jog +
          stage.walkSeconds * (stage.reps - 1) / walk;
      main = ResolvedBlock(
        type: BlockType.main,
        distanceKm: _r2(mainKm / stage.reps),
        durationSeconds: stage.runSeconds,
        paceMinSecondsPerKm: jogBand.$1,
        paceMaxSecondsPerKm: jogBand.$2,
        isRpeOnly: true,
        reps: stage.reps,
        recoverySeconds: stage.walkSeconds,
        label: kWalkRunBlockLabel,
      );
    }

    final runMin = stage.runSeconds ~/ 60;
    return ResolvedWorkout(
      templateId: kWalkRunTemplateId,
      name: stage.isContinuous ? '$runMin-min Run' : 'Walk/Run',
      intent: WorkoutIntent.aerobicBase,
      phase: phase,
      blocks: [
        walkBlock(BlockType.warmup),
        main,
        walkBlock(BlockType.cooldown),
      ],
      coachNote: stage.isContinuous
          ? 'Run the whole $runMin minutes at a pace you could chat at. '
                'Slow down rather than stop.'
          : 'Jog slowly enough to talk, then walk briskly. If a jog feels '
                'hard, slow it down. Walking breaks are part of the plan.',
    );
  }

  /// The week's day shape: a walk/run on each session day, rest otherwise.
  /// Shared by the materialiser, the onboarding reveal and the plan overview
  /// so every view of an Intro plan shows the same week.
  static WeekResolution resolveWeek({
    required int weekNumber,
    required int totalWeeks,
    required List<int> trainingDayIndices,
    required int vdot,
  }) {
    final stage = stageFor(weekNumber, totalWeeks);
    final km = sessionKm(stage, vdot);
    final runDays = sessionDays(trainingDayIndices).toSet();
    final days = [
      for (var d = 0; d < 7; d++)
        runDays.contains(d)
            ? DaySlot(
                weekday: d,
                slotType: SlotType.easy,
                intent: WorkoutIntent.aerobicBase,
                templateId: kWalkRunTemplateId,
                label: 'walk/run',
                distanceKm: km,
              )
            : DaySlot(
                weekday: d,
                slotType: SlotType.rest,
                isRest: true,
                label: 'rest',
              ),
    ];
    return WeekResolution(
      days: days,
      weekNumber: weekNumber,
      phase: TrainingPhase.base,
      targetKm: _r2(km * runDays.length),
    );
  }

  static double _r2(double v) => (v * 100).round() / 100;
}
