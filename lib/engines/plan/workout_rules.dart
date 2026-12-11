/// WorkoutRules — which workout a quality day gets, by rule.
///
/// Replaces the generic "3 weeks per rung on one fixed ladder" for the
/// laddered intents (threshold, VO₂max, race-specific). The workout is chosen
/// from the race distance, the training phase and the runner's experience, and
/// the position inside that phase's list comes from *which week of the phase
/// it is* — not from state carried between weeks. That keeps every plan
/// deterministic and rebuildable: rebuilding mid-plan lands on the same
/// workouts a fresh build would give.
///
/// The ordering follows the published structure of the major coaching
/// systems (see docs/competitor_workout_types_research.md):
///   * threshold work leads, VO₂max comes later in the plan, race-specific
///     work last (Pfitzinger mesocycles; the Marathon Handbook periodised
///     system);
///   * early stamina work is steady-state / cruise intervals, then longer
///     tempo blocks (McMillan: "go longer at a given pace rather than shorter
///     at a faster pace");
///   * VO₂max rotates through rep lengths (the Marathon Handbook: "Rotate
///     these workouts each week") and shifts to race-length reps near the end;
///   * marathon-pace-style work is for half and full marathon plans (Daniels).
///
/// The exact order *inside* a phase is Endura's own design choice: no source
/// publishes it. Phases are short (2–4 non-cutback weeks), so the most
/// important workout of each phase is listed first.
///
/// Pure Dart: no Flutter, no I/O.
library;

import '../../models/race_plan.dart' show WeekTarget;
import '../../models/training_phase.dart';
import '../config/archetype_table.dart' show ExperienceLevel;
import '../config/workout_template_library.dart';

class WorkoutRules {
  const WorkoutRules._();

  /// Intents whose workout is chosen by rule. Everything else (easy, long run,
  /// speed) keeps its existing rotation.
  static const Set<WorkoutIntent> ruleDrivenIntents = {
    WorkoutIntent.threshold,
    WorkoutIntent.vo2max,
    WorkoutIntent.raceSpecific,
  };

  /// The ordered template ids for a slot. Empty when no rule covers the
  /// combination (e.g. maintenance) — the caller falls back to the legacy
  /// ladder. Callers must still filter by the library's own phase/distance
  /// applicability; a test asserts every id here is applicable.
  static List<String> rungsFor({
    required WorkoutIntent intent,
    required RaceDistance race,
    required TrainingPhase phase,
    required ExperienceLevel experience,
  }) {
    return switch (intent) {
      WorkoutIntent.threshold => _threshold(race, phase, experience),
      WorkoutIntent.vo2max => _vo2max(race, phase),
      WorkoutIntent.raceSpecific => _raceSpecific(race, phase),
      _ => const <String>[],
    };
  }

  // ── Threshold ─────────────────────────────────────────────────────────────

  static List<String> _threshold(
    RaceDistance race,
    TrainingPhase phase,
    ExperienceLevel experience,
  ) {
    if (phase == TrainingPhase.taper) {
      // Normal tempo early in the taper, the sharpener in the last week.
      return const ['tempo_continuous', 'cruise_intervals_taper'];
    }

    // Beginners do threshold work only, and never track-style reps first:
    // timed fartlek by effort, then short cruise reps.
    if (experience == ExperienceLevel.beginner) {
      return switch (phase) {
        TrainingPhase.base => const [
          'fartlek_classic',
          'cruise_intervals_400',
          'cruise_intervals_800',
        ],
        TrainingPhase.build => const [
          'cruise_intervals_800',
          'fartlek_classic',
          'tempo_continuous',
        ],
        TrainingPhase.peak => const [
          'tempo_continuous',
          'cruise_intervals_800',
        ],
        _ => const <String>[],
      };
    }

    return switch (phase) {
      TrainingPhase.base => switch (race) {
        // Short races: short threshold reps first.
        RaceDistance.fiveK || RaceDistance.tenK => const [
          'cruise_intervals_400',
          'cruise_intervals_800',
          'tempo_continuous',
        ],
        // Half and marathon: steady-state aerobic-threshold work first.
        RaceDistance.halfMarathon => const [
          'steady_state',
          'cruise_intervals_800',
          'tempo_continuous',
        ],
        RaceDistance.marathon => const [
          'steady_state',
          'tempo_continuous',
          'cruise_intervals_800',
        ],
      },
      TrainingPhase.build => switch (race) {
        RaceDistance.fiveK => const [
          'cruise_intervals_800',
          'tempo_continuous',
          'tempo_intervals',
        ],
        RaceDistance.tenK => const [
          'cruise_intervals_800',
          'cruise_intervals_mile',
          'threshold_progression',
          'tempo_intervals',
        ],
        RaceDistance.halfMarathon => const [
          'cruise_intervals_mile',
          'tempo_continuous',
          'threshold_progression',
          'cruise_intervals_2000',
        ],
        // Marathon runs two threshold days; the second takes the next entry.
        RaceDistance.marathon => const [
          'tempo_continuous',
          'cruise_intervals_2000',
          'threshold_progression',
          'steady_state',
        ],
      },
      TrainingPhase.peak => switch (race) {
        RaceDistance.fiveK => const ['cruise_intervals_800', 'tempo_intervals'],
        RaceDistance.tenK => const [
          'threshold_float',
          'tempo_intervals',
          'cruise_intervals_800',
        ],
        RaceDistance.halfMarathon => const [
          'threshold_float',
          'threshold_progression',
          'tempo_intervals',
        ],
        RaceDistance.marathon => const [
          'tempo_intervals',
          'threshold_float',
          'threshold_progression',
        ],
      },
      _ => const <String>[],
    };
  }

  // ── VO₂max ────────────────────────────────────────────────────────────────

  static List<String> _vo2max(RaceDistance race, TrainingPhase phase) {
    if (phase == TrainingPhase.build) {
      return switch (race) {
        // Easy-on-the-legs 30/30s first, then rotate rep length upward.
        RaceDistance.fiveK || RaceDistance.tenK => const [
          'vo2_thirty_thirty',
          'vo2_600',
          'vo2_classic',
          'vo2_1000',
        ],
        RaceDistance.halfMarathon => const [
          'vo2_600',
          'vo2_classic',
          'vo2_1000',
          'vo2_1200',
        ],
        RaceDistance.marathon => const ['vo2_classic', 'vo2_1000'],
      };
    }
    if (phase == TrainingPhase.peak) {
      // Race-length reps near the end.
      return switch (race) {
        RaceDistance.fiveK => const [
          'vo2_1000',
          'vo2_pyramid',
          'vo2_ladder',
          'vo2_mixed',
        ],
        RaceDistance.tenK => const ['vo2_1000', 'vo2_1200', 'vo2_ladder'],
        RaceDistance.halfMarathon => const [
          'vo2_1000',
          'vo2_1200',
          'vo2_mixed',
        ],
        RaceDistance.marathon => const ['vo2_classic', 'vo2_1000'],
      };
    }
    return const <String>[];
  }

  // ── Race-specific ─────────────────────────────────────────────────────────

  static List<String> _raceSpecific(RaceDistance race, TrainingPhase phase) {
    return switch (phase) {
      TrainingPhase.build => const [
        'race_gp_intervals',
        'race_pace_progression',
      ],
      TrainingPhase.peak => switch (race) {
        RaceDistance.fiveK || RaceDistance.tenK => const [
          'race_gp_intervals',
          'race_pace_progression',
          'race_time_trial',
        ],
        RaceDistance.halfMarathon || RaceDistance.marathon => const [
          'race_gp_intervals',
          'race_negative_split',
          'race_pace_progression',
          'race_simulation',
        ],
      },
      TrainingPhase.taper => const ['race_dress_rehearsal'],
      _ => const <String>[],
    };
  }

  // ── Position inside a phase ───────────────────────────────────────────────

  /// Every fourth week is a cutback (the 3:1 structure the materializer and
  /// the week resolver both use). Cutbacks don't advance the rule position.
  static bool isCutbackWeek(int weekNumber) => weekNumber % 4 == 0;

  /// Where [weekNumber] sits inside its phase, counting non-cutback weeks
  /// only. A cutback week repeats the previous week's position, so it keeps
  /// the same workout at reduced volume.
  static ({int index, int count}) phasePosition({
    required Iterable<WeekTarget> weeks,
    required int weekNumber,
  }) {
    WeekTarget? self;
    for (final w in weeks) {
      if (w.week == weekNumber) {
        self = w;
        break;
      }
    }
    if (self == null) return (index: 0, count: 1);
    var count = 0;
    var before = 0; // non-cutback weeks of this phase earlier than this one
    for (final w in weeks) {
      if (w.phase != self.phase || isCutbackWeek(w.week)) continue;
      count++;
      if (w.week < weekNumber) before++;
    }
    final index = isCutbackWeek(weekNumber) ? (before - 1) : before;
    return (index: index < 0 ? 0 : index, count: count < 1 ? 1 : count);
  }

  /// Weeks spent on one entry before moving to the next: spread the phase's
  /// non-cutback weeks across the list, never less than 1 and never more
  /// than 3 (so a long phase still moves on every 3 weeks).
  static double _weeksPerRung(int phaseWeeks, int rungCount) =>
      (phaseWeeks / rungCount).clamp(1.0, 3.0);

  /// Which entry of a [rungCount]-long list applies in week [weekIndex]
  /// (0-based, non-cutback weeks only) of a phase with [phaseWeeks] such
  /// weeks.
  static int rungIndex({
    required int weekIndex,
    required int phaseWeeks,
    required int rungCount,
  }) {
    if (rungCount <= 1) return 0;
    final wpr = _weeksPerRung(phaseWeeks < 1 ? 1 : phaseWeeks, rungCount);
    return (weekIndex / wpr).floor().clamp(0, rungCount - 1);
  }

  /// Weeks already spent on the current entry (0, 1 or 2) — the session-level
  /// progression step that adds a rep each week on the same workout.
  static int progressionStep({
    required int weekIndex,
    required int phaseWeeks,
    required int rungCount,
  }) {
    if (rungCount < 1) return 0;
    final wpr = _weeksPerRung(phaseWeeks < 1 ? 1 : phaseWeeks, rungCount);
    final rung = rungIndex(
      weekIndex: weekIndex,
      phaseWeeks: phaseWeeks,
      rungCount: rungCount,
    );
    return (weekIndex - rung * wpr).floor().clamp(0, 2);
  }
}
