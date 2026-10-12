// lib/services/coaching_insights_loader.dart
//
// Assembles [QualitySessionObservation]s for Coaching Insights from data that
// already exists — READ-ONLY:
//   • the MaterializedPlan the caller already loaded (planned intent, target
//     paces, the linked run id on each completed day). The loader never calls
//     PlanStore, so it cannot trigger a cache write;
//   • the linked run row (DatabaseService.getRunById, a read): RPE, track
//     samples, GAP, elevation, heart rate, stored weather.
//
// Calculations are reused, not re-implemented: work pace via
// WorkPaceCalculator, heat via WeatherScaler.slowdownPercent, pace parsing via
// paceToSeconds. Only plan-linked runs are used; free runs have no target.
library;

import '../engines/daily/weather_scaler.dart';
import '../engines/plan/materialized_plan.dart';
import '../engines/runtime/work_pace_calculator.dart';
import '../models/scheduled_workout_context.dart';
import '../utils/coaching_insights.dart';
import '../utils/database_service.dart';
import '../utils/stats.dart' show paceToSeconds;
import 'weather_service.dart' show WeatherSnapshot;

/// Reads one run row by its local id. Injectable for tests.
typedef RunLookup = Future<RunRecord?> Function(int id);

class CoachingInsightsLoader {
  final RunLookup _lookupRun;

  CoachingInsightsLoader({RunLookup? lookupRun})
    : _lookupRun = lookupRun ?? DatabaseService.instance.getRunById;

  /// Observations for every completed quality day in [plan] whose date falls
  /// in the insight window ending at [now]. Days whose run can't be read are
  /// skipped — never guessed.
  Future<List<QualitySessionObservation>> load(
    MaterializedPlan plan, {
    required DateTime now,
  }) async {
    final from = now.subtract(
      const Duration(days: CoachingInsights.windowDays),
    );
    final out = <QualitySessionObservation>[];

    for (final week in plan.weeks) {
      for (final day in week.days) {
        final intent = day.intent;
        final workout = day.workout;
        final completion = day.completion;
        if (intent == null || workout == null || completion == null) continue;
        if (!CoachingInsights.qualityIntents.contains(intent)) continue;
        if (completion.completedAt.isBefore(from)) continue;

        // Auto-matched completions carry a synthetic "<date>#<km>" id, not a
        // run row — nothing to read.
        final runId = int.tryParse(completion.runId ?? '');
        if (runId == null) continue;

        RunRecord? run;
        try {
          run = await _lookupRun(runId);
        } catch (_) {
          run = null;
        }
        if (run == null) continue;

        final ctx = ScheduledWorkoutContext.fromParts(
          planId: plan.planId,
          planBuiltAt: plan.builtAt,
          weekNumber: week.weekNumber,
          weekday: day.weekday,
          workout: workout,
        );

        final workPace = WorkPaceCalculator.actualPaceSecPerKm(
          blocks: workout.blocks,
          trackSamples: run.trackSamples,
          distanceKm: run.distanceKm,
          durationSeconds: run.durationSeconds,
        );

        final gapRaw = run.gapAveragePace;
        final gap = gapRaw == null ? null : paceToSeconds(gapRaw);

        final weather = run.weather;
        final slowdown = weather == null
            ? null
            : const WeatherScaler().slowdownPercent(
                WeatherSnapshot(
                  tempC: weather.tempC,
                  apparentTempC: weather.apparentTempC,
                  humidityPercent: weather.humidityPercent,
                  dewPointC: weather.dewPointC,
                  condition: weather.condition,
                  fetchedAt: weather.observedAt,
                ),
              );

        out.add(
          QualitySessionObservation(
            sessionKey: ctx.dayId,
            date: run.date,
            intent: intent,
            workoutName: workout.name,
            targetPaceSecPerKm: ctx.expectedPaceSecPerKm,
            workPaceSecPerKm: workPace,
            // paceToSeconds returns infinity for "--:--"/malformed values.
            gapPaceSecPerKm: gap != null && gap.isFinite && gap > 0
                ? gap
                : null,
            isContinuous: !WorkPaceCalculator.hasRecoveryStructure(
              workout.blocks,
            ),
            distanceKm: run.distanceKm,
            elevationGainM: run.elevationGain,
            // runs.rpe is canonical; the plan-day copy is a fallback.
            rpe: run.rpe ?? completion.rpe?.round(),
            avgHeartRate: run.avgHeartRate,
            heatSlowdownPercent: slowdown,
            tempC: weather?.tempC,
          ),
        );
      }
    }
    return out;
  }
}
