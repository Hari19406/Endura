/// CoachingInsightsLoader — read-only assembly of quality-session evidence
/// from the already-loaded plan + run rows. Also proves that loading and
/// evaluating insights never mutates coaching state or the plan.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/daily/weather_scaler.dart';
import 'package:run_app/engines/memory/engine_memory.dart';
import 'package:run_app/engines/memory/engine_memory_service.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/models/run_weather.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/services/coaching_insights_loader.dart';
import 'package:run_app/services/weather_service.dart';
import 'package:run_app/utils/coaching_insights.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _builtAt = DateTime(2026, 9, 28); // Monday, week-1 start
final _now = DateTime(2026, 10, 12, 20);

ResolvedWorkout _tempo({int min = 295, int max = 305}) => ResolvedWorkout(
  templateId: 'tempo',
  name: 'Tempo Run',
  intent: WorkoutIntent.threshold,
  phase: TrainingPhase.build,
  blocks: [
    ResolvedBlock(
      type: BlockType.main,
      distanceKm: 6,
      paceMinSecondsPerKm: min,
      paceMaxSecondsPerKm: max,
    ),
  ],
);

ResolvedWorkout _easy() => ResolvedWorkout(
  templateId: 'easy',
  name: 'Easy Run',
  intent: WorkoutIntent.aerobicBase,
  phase: TrainingPhase.build,
  blocks: [
    ResolvedBlock(
      type: BlockType.main,
      distanceKm: 6,
      paceMinSecondsPerKm: 360,
      paceMaxSecondsPerKm: 390,
    ),
  ],
);

MaterializedDay _done(
  int weekday,
  WorkoutIntent intent,
  ResolvedWorkout workout,
  String runId, {
  required DateTime at,
  double? rpe,
}) => MaterializedDay(
  weekday: weekday,
  slot: intent == WorkoutIntent.aerobicBase
      ? MaterializedSlot.easy
      : MaterializedSlot.quality1,
  intent: intent,
  templateId: workout.templateId,
  workout: workout,
  completion: DayCompletion(
    completedAt: at,
    actualKm: 8,
    rpe: rpe,
    runId: runId,
  ),
);

MaterializedPlan _plan() => MaterializedPlan(
  planId: 'p1',
  builtAt: _builtAt,
  builtFromVdot: 45,
  inputsFingerprint: 'fp',
  weeks: [
    MaterializedWeek(
      weekNumber: 2,
      phase: TrainingPhase.build,
      targetKm: 40,
      isCutback: false,
      isFrozen: false,
      days: [
        _done(
          1,
          WorkoutIntent.threshold,
          _tempo(),
          '1',
          at: DateTime(2026, 10, 6, 7),
          rpe: 9,
        ), // run row says 4
        _done(
          3,
          WorkoutIntent.aerobicBase,
          _easy(),
          '3',
          at: DateTime(2026, 10, 8, 7),
        ),
        _done(
          4,
          WorkoutIntent.threshold,
          _tempo(),
          '2026-10-09#8.0',
          at: DateTime(2026, 10, 9, 7),
        ), // auto-matched, no run row
        _done(
          5,
          WorkoutIntent.vo2max,
          _tempo(),
          '2',
          at: DateTime(2026, 10, 10, 7),
          rpe: 7,
        ),
      ],
    ),
  ],
);

RunWeather _hot() => RunWeather(
  tempC: 30,
  apparentTempC: 33,
  humidityPercent: 70,
  dewPointC: 24,
  condition: WeatherCondition.clear,
  observedAt: DateTime(2026, 10, 10, 7),
);

final Map<int, RunRecord> _runs = {
  1: RunRecord(
    id: 1,
    distanceKm: 8,
    averagePace: '4:45',
    durationSeconds: 2280, // 285 s/km whole-run
    date: DateTime(2026, 10, 6, 7),
    routePolyline: '',
    workoutType: 'tempo',
    rpe: 4,
    avgHeartRate: 165,
  ),
  2: RunRecord(
    id: 2,
    distanceKm: 8,
    averagePace: '5:20',
    durationSeconds: 2560, // 320 s/km
    date: DateTime(2026, 10, 10, 7),
    routePolyline: '',
    workoutType: 'interval',
    gapAveragePace: '--:--',
    weather: _hot(),
  ),
  3: RunRecord(
    id: 3,
    distanceKm: 6,
    averagePace: '6:10',
    durationSeconds: 2220,
    date: DateTime(2026, 10, 8, 7),
    routePolyline: '',
  ),
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('assembly', () {
    late List<int> lookedUp;
    late CoachingInsightsLoader loader;

    setUp(() {
      lookedUp = [];
      loader = CoachingInsightsLoader(
        lookupRun: (id) async {
          lookedUp.add(id);
          return _runs[id];
        },
      );
    });

    test('only linked quality sessions with a readable run row', () async {
      final obs = await loader.load(_plan(), now: _now);
      expect(obs.map((o) => o.sessionKey), ['p1::w2::d1', 'p1::w2::d5']);
      // Auto-matched id never looked up; the easy day is read for easy-run
      // insights.
      expect(lookedUp, [1, 3, 2]);
    });

    test('easy runs carry their pace range and whole-run pace', () async {
      final inputs = await loader.loadInputs(_plan(), now: _now);
      expect(inputs.easy, hasLength(1));
      final e = inputs.easy.single;
      expect(e.sessionKey, 'p1::w2::d3');
      expect(e.targetPaceMinSecPerKm, 360);
      expect(e.targetPaceMaxSecPerKm, 390);
      expect(e.workPaceSecPerKm, closeTo(370, 0.01)); // 2220 s / 6 km
    });

    test('planned vs done over two weeks, and the next open run', () async {
      final base = _plan();
      final week = base.weeks.single;
      final plan = MaterializedPlan(
        planId: base.planId,
        builtAt: base.builtAt,
        builtFromVdot: base.builtFromVdot,
        inputsFingerprint: base.inputsFingerprint,
        weeks: [
          MaterializedWeek(
            weekNumber: week.weekNumber,
            phase: week.phase,
            targetKm: week.targetKm,
            isCutback: week.isCutback,
            isFrozen: week.isFrozen,
            days: [
              ...week.days,
              // Sun 11 Oct: planned, not done → counts as planned.
              MaterializedDay(
                weekday: 5 + 1,
                slot: MaterializedSlot.easy,
                intent: WorkoutIntent.aerobicBase,
                templateId: 'easy',
                workout: _easy(),
              ),
            ],
          ),
          MaterializedWeek(
            weekNumber: 3,
            phase: TrainingPhase.build,
            targetKm: 40,
            isCutback: false,
            isFrozen: false,
            days: [
              // Mon 12 Oct (today), still open → next run.
              MaterializedDay(
                weekday: 0,
                slot: MaterializedSlot.easy,
                intent: WorkoutIntent.aerobicBase,
                templateId: 'easy',
                workout: _easy(),
              ),
            ],
          ),
        ],
      );
      final inputs = await loader.loadInputs(plan, now: _now);
      expect(inputs.adherence!.planned, 5);
      expect(inputs.adherence!.completed, 4);
      expect(inputs.nextRun!.date, DateTime(2026, 10, 12));
      expect(inputs.nextRun!.workoutName, 'Easy Run');
    });

    test('maps existing data without re-implementing calculations', () async {
      final obs = await loader.load(_plan(), now: _now);
      final first = obs.first;
      expect(first.targetPaceSecPerKm, 300); // midpoint of 295–305
      expect(first.workPaceSecPerKm, closeTo(285, 0.01)); // whole-run
      expect(first.rpe, 4, reason: 'runs.rpe wins over the plan-day copy');
      expect(first.avgHeartRate, 165);
      expect(first.heatSlowdownPercent, isNull, reason: 'no stored weather');

      final second = obs.last;
      expect(second.rpe, 7, reason: 'plan-day RPE is the fallback');
      expect(second.gapPaceSecPerKm, isNull, reason: '"--:--" is not a pace');
      final w = _hot();
      expect(
        second.heatSlowdownPercent,
        const WeatherScaler().slowdownPercent(
          WeatherSnapshot(
            tempC: w.tempC,
            apparentTempC: w.apparentTempC,
            humidityPercent: w.humidityPercent,
            dewPointC: w.dewPointC,
            condition: w.condition,
            fetchedAt: w.observedAt,
          ),
        ),
      );
      expect(second.tempC, 30);
    });

    test(
      'a failing run lookup skips the session instead of throwing',
      () async {
        final failing = CoachingInsightsLoader(
          lookupRun: (_) async => throw StateError('db closed'),
        );
        expect(await failing.load(_plan(), now: _now), isEmpty);
      },
    );
  });

  group('read-only boundary', () {
    test(
      'loading + evaluating never mutates coaching state or the plan',
      () async {
        final memoryService = EngineMemoryService();
        await memoryService.save(
          const EngineMemory(vdotScore: 47, pendingVdotNudge: 2),
          syncToCloud: false,
        );
        final plan = _plan();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'materialized_plan_v1',
          jsonEncode(plan.toJson()),
        );

        Map<String, Object?> snapshot() => {
          for (final k in prefs.getKeys()) k: prefs.get(k),
        };
        final prefsBefore = snapshot();
        final planBefore = jsonEncode(plan.toJson());

        final loader = CoachingInsightsLoader(
          lookupRun: (id) async => _runs[id],
        );
        final results = <CoachingInsight>[];
        for (var i = 0; i < 2; i++) {
          final obs = await loader.load(plan, now: _now);
          results.add(CoachingInsights.evaluate(obs, now: _now));
        }

        expect(snapshot(), prefsBefore);
        expect(jsonEncode(plan.toJson()), planBefore);
        final memory = await memoryService.load();
        expect(memory.vdotScore, 47);
        expect(memory.pendingVdotNudge, 2);

        expect(results[1].fingerprint, results[0].fingerprint);
        expect(results[1].interpretation, results[0].interpretation);
      },
    );
  });
}
