/// Run-in-context facts for the share card that no single screen has: where
/// the run sits in the training plan (Plan Progress) and the history signals
/// Max's share line reacts to (run count, longest run, cutback/taper).
///
/// Everything is computed for the run's own date, so sharing an old run from
/// History shows the plan week it was in, not this week. Every failure
/// resolves to an empty context — the templates fall back gracefully.
library;

import '../engines/memory/engine_memory_service.dart';
import '../models/race_plan.dart';
import '../models/training_phase.dart';
import '../utils/database_service.dart';
import '../utils/plan_calendar.dart';

class SharePlanProgress {
  final int week;
  final int totalWeeks;
  final TrainingPhase phase;

  /// Days from the run's date to race day (0 = the run was on race day).
  final int daysToRace;

  /// e.g. `MARATHON`, `5K`.
  final String raceLabel;
  final bool isCutbackWeek;

  const SharePlanProgress({
    required this.week,
    required this.totalWeeks,
    required this.phase,
    required this.daysToRace,
    required this.raceLabel,
    required this.isCutbackWeek,
  });

  bool get isRaceDay => daysToRace == 0;
}

class ShareRunContext {
  /// Null when no race plan covered the run's date.
  final SharePlanProgress? plan;

  /// 1-based position of this run among all the athlete's runs.
  final int runNumber;

  /// 1-based position of this run among the runs in its calendar year.
  final int runNumberThisYear;

  final bool isLongestRun;

  const ShareRunContext({
    this.plan,
    this.runNumber = 0,
    this.runNumberThisYear = 0,
    this.isLongestRun = false,
  });

  static const empty = ShareRunContext();
}

String raceLabelFor(String goalRace) => switch (goalRace.toLowerCase()) {
  '5k' => '5K',
  '10k' => '10K',
  'half_marathon' || 'half' || '21k' => 'HALF MARATHON',
  'marathon' || '42k' => 'MARATHON',
  _ => goalRace.toUpperCase(),
};

class ShareContextLoader {
  const ShareContextLoader._();

  static Future<ShareRunContext> load({
    required DateTime runDate,
    required double distanceKm,
  }) async {
    try {
      // A few seconds of slack so the run itself (saved just before the
      // post-run summary opens) is counted even if timestamps differ slightly.
      final cutoff = runDate.add(const Duration(seconds: 5));
      final runs = await loadSavedRuns();
      final upTo = runs.where((r) => !r.date.isAfter(cutoff)).toList();
      final before = upTo
          .where(
            (r) =>
                r.date.isBefore(runDate.subtract(const Duration(seconds: 5))),
          )
          .toList();
      final runNumber = upTo.isEmpty ? 1 : upTo.length;
      final runNumberThisYear = upTo
          .where((r) => r.date.year == runDate.year)
          .length
          .clamp(1, 1 << 30);
      final longestBefore = before.isEmpty
          ? 0.0
          : before.map((r) => r.distance).reduce((a, b) => a > b ? a : b);

      final memory = await EngineMemoryService().load();
      return ShareRunContext(
        plan: _planProgress(memory.racePlan, runDate),
        runNumber: runNumber,
        runNumberThisYear: runNumberThisYear,
        isLongestRun: before.isNotEmpty && distanceKm > longestBefore,
      );
    } catch (_) {
      return ShareRunContext.empty;
    }
  }

  static SharePlanProgress? _planProgress(RacePlan? plan, DateTime runDate) {
    if (plan == null || plan.weeks.isEmpty) return null;
    final day = PlanCalendar.dateOnly(runDate);
    final raceDay = PlanCalendar.dateOnly(plan.raceDate);
    if (day.isBefore(plan.startDate) || day.isAfter(raceDay)) return null;

    final week = plan.currentWeekNumber(day);
    final target = plan.currentWeek(day) ?? plan.weeks.last;
    final idx = week - 1;
    final isCutback =
        idx > 0 &&
        target.phase != TrainingPhase.taper &&
        target.targetKm < plan.weeks[idx - 1].targetKm * 0.95;

    return SharePlanProgress(
      week: week,
      totalWeeks: plan.totalWeeks,
      phase: target.phase,
      daysToRace: PlanCalendar.daysBetween(day, raceDay),
      raceLabel: raceLabelFor(plan.goalRace),
      isCutbackWeek: isCutback,
    );
  }
}
