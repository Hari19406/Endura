/// PlanMaterializer — turns a RacePlan skeleton into a full MaterializedPlan:
/// every week resolved through WeekResolver, every workout resolved through
/// WorkoutResolver with real paces. Runs at plan creation and on any input
/// change; completed weeks from a prior plan are carried over frozen.
library;

import '../config/archetype_table.dart' show ExperienceLevel;
import '../config/workout_template_library.dart';
import '../core/pace_table.dart';
import '../core/vdot_calculator.dart' show PRDistance;
import '../../models/race_plan.dart';
import '../../models/training_phase.dart';
import '../../utils/plan_calendar.dart';
import 'materialized_plan.dart';
import 'walk_run_program.dart';
import 'week_resolver.dart';
import 'workout_rules.dart';
import 'workout_resolver.dart';

class PlanMaterializer {
  final WeekResolver _weekResolver;
  final WorkoutResolver _workoutResolver;

  const PlanMaterializer({
    WeekResolver? weekResolver,
    WorkoutResolver? workoutResolver,
  }) : _weekResolver = weekResolver ?? const WeekResolver(),
       _workoutResolver = workoutResolver ?? const WorkoutResolver();

  static const int _recentTemplateCap = 14;

  /// Weeks worked on one ladder rung before it advances (step 0,1,2 → advance).
  static const int _maxProgressionStep = 2;

  /// Top rung index per laddered intent name.
  static final Map<String, int> _maxRung = {
    for (final e in ladderTemplateIds.entries) e.key.name: e.value.length - 1,
  };

  MaterializedPlan materialize({
    required RacePlan skeleton,
    required List<int> trainingDayIndices,
    required int? longRunDayIndex,
    required RaceDistance raceDistance,
    required ExperienceLevel experienceLevel,
    required int vdot,
    int tempoVdotOffset = 0,
    int speedVdotOffset = 0,
    required String inputsFingerprint,
    MaterializedPlan? previous,

    /// Intro to running: every session is a WalkRunProgram walk/run instead
    /// of a WeekResolver/WorkoutResolver week. False for every other plan.
    bool walkRun = false,
  }) {
    // Date anchor: the Monday of the week the plan was created in, taken from
    // the skeleton — not from "now" — so a rebuild on any later day (a settings
    // edit, Home's self-heal) can't slide week 1. Slot weekdays are real
    // calendar weekdays (0 = Monday), so the anchor MUST be a Monday. Stored as
    // local-midnight (no `Z`) so no timezone can shift the calendar date.
    final builtAt = PlanCalendar.mondayOf(skeleton.createdAt);
    final startDate = PlanCalendar.dateOnly(skeleton.createdAt);
    final planId =
        previous?.planId ??
        'plan_${skeleton.createdAt.millisecondsSinceEpoch}';

    final ladderState = <String, int>{...?previous?.ladderState};
    final sessionProgress = <String, int>{...?previous?.sessionProgress};
    final recentTemplateIds = <String>[];

    if (walkRun) {
      return _materializeWalkRun(
        skeleton: skeleton,
        trainingDayIndices: trainingDayIndices,
        vdot: vdot,
        inputsFingerprint: inputsFingerprint,
        previous: previous,
        planId: planId,
        builtAt: builtAt,
        startDate: startDate,
        ladderState: ladderState,
        sessionProgress: sessionProgress,
      );
    }

    final paceTable = PaceTable(
      vdot.clamp(30, 85),
      tempoOffset: tempoVdotOffset,
      speedOffset: speedVdotOffset,
    );
    final resolverContext = ResolverContext(
      paceTable: paceTable,
      goalRaceDistance: _toPrDistance(raceDistance),
      goalRaceTimeSeconds: null,
    );
    final experienceStr = _experienceStr(experienceLevel);

    final weeks = <MaterializedWeek>[];
    var taperWeekCount = 0;

    for (final target in skeleton.weeks) {
      final weekNumber = target.week;
      final phase = target.phase;
      final isCutback = weekNumber % 4 == 0;
      // Which week of its phase this is (non-cutback weeks): drives the rule
      // table that picks threshold / VO₂max / race-specific workouts.
      final phasePos = WorkoutRules.phasePosition(
        weeks: skeleton.weeks,
        weekNumber: weekNumber,
      );

      // Carry a completed week over untouched.
      final prior = previous?.weekByNumber(weekNumber);
      if (prior != null && prior.isFrozen) {
        weeks.add(prior);
        if (phase == TrainingPhase.taper) taperWeekCount++;
        continue;
      }

      final taperWeekNumber =
          phase == TrainingPhase.taper ? taperWeekCount + 1 : 1;

      final resolution = _weekResolver.resolve(
        weekTarget: target,
        trainingDayIndices: trainingDayIndices,
        raceDistance: raceDistance,
        phase: phase,
        experienceLevel: experienceLevel,
        currentWeeklyKm: target.targetKm,
        longRunDayIndex: longRunDayIndex,
        weekNumber: weekNumber,
        recentTemplateIds: List<String>.from(recentTemplateIds),
        isCutbackWeek: isCutback,
        taperWeekNumber: taperWeekNumber,
        ladderPositions: ladderState,
        sessionProgress: sessionProgress,
        phaseWeekIndex: phasePos.index,
        phaseWeekCount: phasePos.count,
      );

      ladderState.addAll(resolution.updatedLadderPositions);
      if (phase == TrainingPhase.taper) taperWeekCount++;

      final days = <MaterializedDay>[];
      for (final slot in resolution.days) {
        if (slot.isRest || slot.templateId == null) {
          days.add(
            MaterializedDay(
              weekday: slot.weekday,
              slot: _mapSlot(slot.slotType),
            ),
          );
          continue;
        }

        final template = WorkoutLibrary.byId(slot.templateId!);
        ResolvedWorkout? workout;
        if (template != null) {
          final totalKm =
              slot.distanceKm ??
              (resolution.targetKm /
                  resolution.days.where((d) => d.isTraining).length);
          workout = _workoutResolver.resolveTemplate(
            template: template,
            variant: WorkoutLibrary.getVariant(template, phase),
            totalDistanceKm: totalKm,
            resolverContext: resolverContext,
            phase: phase,
            intent: slot.intent ?? template.intent,
            experienceLevel: experienceStr,
            progressionStep: slot.progressionStep,
          );
          recentTemplateIds.add(template.id);
          while (recentTemplateIds.length > _recentTemplateCap) {
            recentTemplateIds.removeAt(0);
          }
        }

        days.add(
          MaterializedDay(
            weekday: slot.weekday,
            slot: _mapSlot(slot.slotType),
            intent: slot.intent,
            templateId: slot.templateId,
            progressionStep: slot.progressionStep,
            workout: workout,
          ),
        );
      }

      weeks.add(
        MaterializedWeek(
          weekNumber: weekNumber,
          phase: phase,
          targetKm: resolution.targetKm,
          isCutback: isCutback,
          isFrozen: false,
          days: days,
        ),
      );

      // ── Advance the ladders for next week ──────────────────────────────
      // Quality intents use session-level progression: work a rung for a few
      // weeks (getting harder via +reps), then advance to a harder template.
      // Endurance is distance-driven, so its long-run template just rotates
      // each week for variety. Cutback weeks don't count toward progression.
      if (!isCutback) {
        final usedLadderIntents = resolution.days
            .where((d) => !d.isRest && d.intent != null)
            .map((d) => d.intent!.name)
            .where(_maxRung.containsKey)
            .toSet();
        for (final name in usedLadderIntents) {
          final top = _maxRung[name] ?? 0;
          if (name == WorkoutIntent.endurance.name) {
            ladderState[name] = ((ladderState[name] ?? 0) + 1) % (top + 1);
            continue;
          }
          final step = sessionProgress[name] ?? 0;
          if (step >= _maxProgressionStep) {
            ladderState[name] = ((ladderState[name] ?? 0) + 1).clamp(0, top);
            sessionProgress[name] = 0;
          } else {
            sessionProgress[name] = step + 1;
          }
        }
      }
    }

    return MaterializedPlan(
      planId: planId,
      builtAt: builtAt,
      startDate: startDate,
      builtFromVdot: vdot.clamp(30, 85),
      tempoVdotOffset: tempoVdotOffset,
      speedVdotOffset: speedVdotOffset,
      inputsFingerprint: inputsFingerprint,
      weeks: weeks,
      ladderState: Map.unmodifiable(ladderState),
      sessionProgress: Map.unmodifiable(sessionProgress),
    );
  }

  /// Intro to running. Same frozen-week carry-over as the race path; every
  /// other week comes from [WalkRunProgram.resolveWeek], one walk/run session
  /// per session day. Paces use the Intro-scope VDOT ([IntroPacing]), while
  /// `builtFromVdot` keeps the engine's global 30–85 clamp.
  MaterializedPlan _materializeWalkRun({
    required RacePlan skeleton,
    required List<int> trainingDayIndices,
    required int vdot,
    required String inputsFingerprint,
    required MaterializedPlan? previous,
    required String planId,
    required DateTime builtAt,
    required DateTime startDate,
    required Map<String, int> ladderState,
    required Map<String, int> sessionProgress,
  }) {
    final introVdot = IntroPacing.effectiveVdot(vdot);
    final totalWeeks = skeleton.weeks.length;
    final weeks = <MaterializedWeek>[];
    for (final target in skeleton.weeks) {
      final prior = previous?.weekByNumber(target.week);
      if (prior != null && prior.isFrozen) {
        weeks.add(prior);
        continue;
      }
      final resolution = WalkRunProgram.resolveWeek(
        weekNumber: target.week,
        totalWeeks: totalWeeks,
        trainingDayIndices: trainingDayIndices,
        vdot: introVdot,
      );
      final workout = WalkRunProgram.workoutFor(
        stage: WalkRunProgram.stageFor(target.week, totalWeeks),
        vdot: introVdot,
      );
      weeks.add(
        MaterializedWeek(
          weekNumber: target.week,
          phase: TrainingPhase.base,
          targetKm: resolution.targetKm,
          // No 3:1 cutbacks: the walk/run progression repeats stages instead.
          isCutback: false,
          isFrozen: false,
          days: [
            for (final slot in resolution.days)
              slot.isRest
                  ? MaterializedDay(
                      weekday: slot.weekday,
                      slot: MaterializedSlot.rest,
                    )
                  : MaterializedDay(
                      weekday: slot.weekday,
                      slot: MaterializedSlot.easy,
                      intent: slot.intent,
                      templateId: slot.templateId,
                      workout: workout,
                    ),
          ],
        ),
      );
    }
    return MaterializedPlan(
      planId: planId,
      builtAt: builtAt,
      startDate: startDate,
      builtFromVdot: vdot.clamp(30, 85),
      inputsFingerprint: inputsFingerprint,
      weeks: weeks,
      ladderState: Map.unmodifiable(ladderState),
      sessionProgress: Map.unmodifiable(sessionProgress),
    );
  }

  // ── mapping helpers ──────────────────────────────────────────────────────

  static MaterializedSlot _mapSlot(SlotType s) => switch (s) {
    SlotType.easy => MaterializedSlot.easy,
    SlotType.quality1 => MaterializedSlot.quality1,
    SlotType.quality2 => MaterializedSlot.quality2,
    SlotType.longRun => MaterializedSlot.longRun,
    SlotType.mediumLong => MaterializedSlot.mediumLong,
    SlotType.rest => MaterializedSlot.rest,
  };

  static PRDistance _toPrDistance(RaceDistance r) => switch (r) {
    RaceDistance.fiveK => PRDistance.fiveK,
    RaceDistance.tenK => PRDistance.tenK,
    RaceDistance.halfMarathon => PRDistance.halfMarathon,
    RaceDistance.marathon => PRDistance.marathon,
  };

  static String _experienceStr(ExperienceLevel e) => switch (e) {
    ExperienceLevel.beginner => 'beginner',
    ExperienceLevel.intermediate => 'intermediate',
    ExperienceLevel.advanced => 'advanced',
  };
}
