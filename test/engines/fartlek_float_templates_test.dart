/// Fartlek and Float Threshold templates (threshold intent).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/core/pace_table.dart';
import 'package:run_app/engines/plan/week_resolver.dart';
import 'package:run_app/engines/plan/workout_resolver.dart';
import 'package:run_app/models/training_phase.dart';

void main() {
  const resolver = WorkoutResolver();
  final ctx = ResolverContext(paceTable: PaceTable(48));

  ResolvedWorkout resolve(
    String id,
    TrainingPhase phase,
    double km, {
    int step = 0,
  }) {
    final t = WorkoutLibrary.byId(id)!;
    return resolver.resolveTemplate(
      template: t,
      variant: WorkoutLibrary.getVariant(t, phase),
      totalDistanceKm: km,
      resolverContext: ctx,
      phase: phase,
      intent: t.intent,
      experienceLevel: 'advanced',
      progressionStep: step,
    );
  }

  group('ladder', () {
    test('both are appended to the end of the threshold ladder', () {
      final ladder = ladderTemplateIds[WorkoutIntent.threshold]!;
      expect(ladder.sublist(ladder.length - 2), [
        'fartlek_classic',
        'threshold_float',
      ]);
      // Existing rungs keep their indices.
      expect(ladder.indexOf('cruise_intervals_400'), 0);
      expect(ladder.indexOf('tempo_intervals'), 6);
    });
  });

  group('Fartlek', () {
    test('is timed 2 min surges at tempo with easy jogs, scaled by phase', () {
      for (final (phase, reps, rec) in const [
        (TrainingPhase.base, 6, 90),
        (TrainingPhase.build, 8, 60),
        (TrainingPhase.peak, 10, 60),
      ]) {
        final w = resolve('fartlek_classic', phase, 9);
        final main = w.blocks.singleWhere((b) => b.type == BlockType.main);
        expect(main.durationSeconds, 120, reason: phase.name);
        expect(main.reps, reps, reason: phase.name);
        expect(main.recoverySeconds, rec, reason: phase.name);
        expect(main.label, kFartlekLabel);
        expect(w.intent, WorkoutIntent.threshold);
      }
    });
  });

  group('Float Threshold', () {
    test('alternates 1 km threshold reps with 400 m marathon-pace floats', () {
      final w = resolve('threshold_float', TrainingPhase.build, 12);
      final work = w.blocks
          .where((b) => b.type != BlockType.warmup && b.type != BlockType.cooldown)
          .toList();
      expect(work.length, 7); // 4 reps + 3 floats
      for (var i = 0; i < work.length; i++) {
        final b = work[i];
        if (i.isEven) {
          expect(b.type, BlockType.main);
          expect(b.distanceKm, 1.0);
          expect(b.label, kThresholdRepLabel);
        } else {
          expect(b.type, BlockType.recovery);
          expect(b.distanceKm, 0.4);
          expect(b.label, kFloatLabel);
          // Float is slower than the rep, but a real pace window, not a jog.
          expect(b.paceMinSecondsPerKm, greaterThan(work[0].paceMaxSecondsPerKm));
          expect(b.isRpeOnly, isFalse);
        }
      }
    });

    test('float distance counts toward the day total', () {
      final w = resolve('threshold_float', TrainingPhase.build, 12);
      expect(w.totalDistanceKm, closeTo(12.0, 0.5));
    });

    test('peak runs more reps than build, progression adds up to the cap', () {
      int reps(TrainingPhase p, double km, [int step = 0]) =>
          resolve('threshold_float', p, km, step: step)
              .blocks
              .where((b) => b.label == kThresholdRepLabel)
              .length;
      expect(reps(TrainingPhase.build, 14), 4);
      expect(reps(TrainingPhase.peak, 14), 5);
      expect(reps(TrainingPhase.build, 14, 2), 5); // build cap
      expect(reps(TrainingPhase.peak, 16, 2), 6); // peak cap
    });

    test('a tight budget drops reps but never below 3', () {
      final w = resolve('threshold_float', TrainingPhase.peak, 6);
      expect(w.blocks.where((b) => b.label == kThresholdRepLabel).length, 3);
    });
  });
}
