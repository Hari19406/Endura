// lib/services/coaching_insights_loader.dart
//
// Assembles [CoachingInputs] for Coaching Insights from data that already
// exists — READ-ONLY:
//   • the MaterializedPlan the caller already loaded (planned intent, target
//     paces, the linked run id on each completed day). The loader never calls
//     PlanStore, so it cannot trigger a cache write;
//   • the linked run row (DatabaseService.getRunById, a read): RPE, track
//     samples, GAP, elevation, heart rate, stored weather.
//
// Calculations are reused, not re-implemented: work pace via
// WorkPaceCalculator, heat via WeatherScaler.slowdownPercent, pace parsing via
// paceToSeconds. Only plan-linked runs are used; free runs have no target.
// Planned-vs-done counts and the next run come from the plan alone.
library;

import '../engines/daily/weather_scaler.dart';
import '../engines/plan/materialized_plan.dart';
import '../engines/runtime/work_pace_calculator.dart';
import '../models/scheduled_workout_context.dart';
import '../utils/coaching_insights.dart';
import '../utils/database_service.dart';
import '../utils/plan_calendar.dart';
import '../utils/stats.dart' show paceToSeconds;
import 'weather_service.dart' show WeatherSnapshot;

/// Reads one run row by its local id. Injectable for tests.
typedef RunLookup = Future<RunRecord?> Function(int id);

class CoachingInsightsLoader {
  final RunLookup _lookupRun;

  CoachingInsightsLoader({RunLookup? lookupRun})
    : _lookupRun = lookupRun ?? DatabaseService.instance.getRunById;

  /// Quality-session observations only (see [loadInputs]).
  Future<List<QualitySessionObservation>> load(
    MaterializedPlan plan, {
    required DateTime now,
  }) async => (await loadInputs(plan, now: now)).quality;

  /// Everything [CoachingInsights.evaluateAll] needs, as of [now]:
  /// completed quality and easy/long days inside the insight window (days
  /// whose run can't be read are skipped — never guessed), planned-vs-done
  /// counts over the consistency window, and the next planned run.
  Future<CoachingInputs> loadInputs(
    MaterializedPlan plan, {
    required DateTime now,
  }) async {
    final from = now.subtract(
      const Duration(days: CoachingInsights.windowDays),
    );
    final today = DateTime(now.year, now.month, now.day);
    final adherenceFrom = today.subtract(
      const Duration(days: CoachingInsights.adherenceDays - 1),
    );
    final quality = <QualitySessionObservation>[];
    final easy = <EasyRunObservation>[];
    var planned = 0;
    var completed = 0;
    UpcomingRun? nextRun;
    var restToday = false;

    for (final week in plan.weeks) {
      for (final day in week.days) {
        final intent = day.intent;
        final workout = day.workout;
        if (workout == null || day.isRest) {
          if (PlanCalendar.dateFor(
                plan.builtAt,
                week.weekNumber,
                day.weekday,
              ) ==
              today) {
            restToday = true;
          }
          continue;
        }

        final ctx = ScheduledWorkoutContext.fromParts(
          planId: plan.planId,
          planBuiltAt: plan.builtAt,
          weekNumber: week.weekNumber,
          weekday: day.weekday,
          workout: workout,
        );
        final date = ctx.scheduledDate;

        // Consistency: past days in the window, today once it's done.
        final isToday = date == today;
        if (!date.isBefore(adherenceFrom) &&
            (date.isBefore(today) || (isToday && day.isCompleted))) {
          planned++;
          if (day.isCompleted) completed++;
        }

        // Next run: the earliest day from today on that's still open.
        if (!date.isBefore(today) &&
            !day.isCompleted &&
            !day.isSkipped &&
            (nextRun == null || date.isBefore(nextRun.date))) {
          nextRun = UpcomingRun(date: date, workoutName: workout.name);
        }

        final completion = day.completion;
        if (intent == null || completion == null) continue;
        final isQuality = CoachingInsights.qualityIntents.contains(intent);
        final isEasy = CoachingInsights.easyIntents.contains(intent);
        if (!isQuality && !isEasy) continue;
        if (completion.completedAt.isBefore(from)) continue;
        final continuous = !WorkPaceCalculator.hasRecoveryStructure(
          workout.blocks,
        );
        // Easy/long runs are judged on a pace range over one continuous
        // effort; RPE-only or structured ones are left out.
        if (isEasy &&
            (!continuous ||
                ctx.targetPaceMinSecPerKm == null ||
                ctx.targetPaceMaxSecPerKm == null)) {
          continue;
        }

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

        final workPace = WorkPaceCalculator.actualPaceSecPerKm(
          blocks: workout.blocks,
          trackSamples: run.trackSamples,
          distanceKm: run.distanceKm,
          durationSeconds: run.durationSeconds,
        );

        final gapRaw = run.gapAveragePace;
        final gapParsed = gapRaw == null ? null : paceToSeconds(gapRaw);
        // paceToSeconds returns infinity for "--:--"/malformed values.
        final gap = gapParsed != null && gapParsed.isFinite && gapParsed > 0
            ? gapParsed
            : null;
        // runs.rpe is canonical; the plan-day copy is a fallback.
        final rpe = run.rpe ?? completion.rpe?.round();

        if (isEasy) {
          easy.add(
            EasyRunObservation(
              sessionKey: ctx.dayId,
              date: run.date,
              intent: intent,
              workoutName: workout.name,
              targetPaceMinSecPerKm: ctx.targetPaceMinSecPerKm!,
              targetPaceMaxSecPerKm: ctx.targetPaceMaxSecPerKm!,
              workPaceSecPerKm: workPace,
              gapPaceSecPerKm: gap,
              distanceKm: run.distanceKm,
              elevationGainM: run.elevationGain,
              rpe: rpe,
            ),
          );
          continue;
        }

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

        quality.add(
          QualitySessionObservation(
            sessionKey: ctx.dayId,
            date: run.date,
            intent: intent,
            workoutName: workout.name,
            targetPaceSecPerKm: ctx.expectedPaceSecPerKm,
            workPaceSecPerKm: workPace,
            gapPaceSecPerKm: gap,
            isContinuous: continuous,
            distanceKm: run.distanceKm,
            elevationGainM: run.elevationGain,
            rpe: rpe,
            avgHeartRate: run.avgHeartRate,
            heatSlowdownPercent: slowdown,
            tempC: weather?.tempC,
          ),
        );
      }
    }
    return CoachingInputs(
      quality: quality,
      easy: easy,
      adherence: PlanAdherence(planned: planned, completed: completed),
      nextRun: nextRun,
      restToday: restToday,
    );
  }
}
