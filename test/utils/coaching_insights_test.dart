/// Coaching Insights V1 — pure interpretation of recent plan quality sessions.
/// Deterministic, read-only; thresholds are provisional.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/utils/coaching_insights.dart';

final _now = DateTime(2026, 10, 12, 20);

/// A threshold session `daysAgo` days back: 300 s/km target by default, flat,
/// mild weather, rated.
QualitySessionObservation _obs(
  String key, {
  int daysAgo = 2,
  int? target = 300,
  double? work = 300,
  double? gap,
  bool continuous = true,
  double km = 8,
  double elev = 0,
  int? rpe = 6,
  int? hr,
  double? slowdown = 0,
  double? temp = 15,
  WorkoutIntent intent = WorkoutIntent.threshold,
}) => QualitySessionObservation(
  sessionKey: key,
  date: _now.subtract(Duration(days: daysAgo)),
  intent: intent,
  workoutName: 'Tempo $key',
  targetPaceSecPerKm: target,
  workPaceSecPerKm: work,
  gapPaceSecPerKm: gap,
  isContinuous: continuous,
  distanceKm: km,
  elevationGainM: elev,
  rpe: rpe,
  avgHeartRate: hr,
  heatSlowdownPercent: slowdown,
  tempC: temp,
);

CoachingInsight _eval(List<QualitySessionObservation> obs) =>
    CoachingInsights.evaluate(obs, now: _now);

void main() {
  group('trends', () {
    test('consistent improvement across qualifying sessions', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 285, rpe: 4),
        _obs('b', daysAgo: 6, work: 287, rpe: 5),
        _obs('c', daysAgo: 10, work: 284, rpe: 4),
      ]);
      expect(i.kind, InsightKind.aheadOfTargets);
      expect(i.suggestsPaceReview, isTrue);
      expect(i.suggestion, contains('may be worth reviewing'));
    });

    test('a single unusually fast workout does not trigger a trend', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 265, rpe: 4), // one outlier
        _obs('b', daysAgo: 6, work: 302),
        _obs('c', daysAgo: 10, work: 298),
        _obs('d', daysAgo: 14, work: 301),
      ]);
      expect(i.kind, InsightKind.onTarget);
      expect(i.suggestsPaceReview, isFalse);
    });

    test('repeatedly difficult workouts → observational, no pace review', () {
      final i = _eval([
        _obs('a', daysAgo: 2, rpe: 8),
        _obs('b', daysAgo: 6, rpe: 9),
      ]);
      expect(i.kind, InsightKind.harderThanPrescribed);
      expect(i.suggestsPaceReview, isFalse);
      expect(i.suggestion, isNot(contains('review')));
      expect(i.suggestion, contains('Worth watching'));
    });

    test('hard sessions in heat are not counted as evidence', () {
      final i = _eval([
        _obs('a', daysAgo: 2, rpe: 9, slowdown: 4, temp: 31),
        _obs('b', daysAgo: 6, rpe: 8, slowdown: 3, temp: 29),
      ]);
      expect(i.kind, isNot(InsightKind.harderThanPrescribed));
      expect(i.limitations.join(' '), contains('hot conditions'));
    });

    test('slower than target in heat is not a slower signal', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 285, rpe: 4),
        _obs('b', daysAgo: 6, work: 320, rpe: 6, slowdown: 5),
        _obs('c', daysAgo: 10, work: 286, rpe: 5),
      ]);
      expect(i.kind, InsightKind.aheadOfTargets);
    });

    test('conflicting pace signals → mixedSignals, no conclusion', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 280, rpe: 4),
        _obs('b', daysAgo: 6, work: 320, rpe: 7),
      ]);
      expect(i.kind, InsightKind.mixedSignals);
      expect(i.suggestsPaceReview, isFalse);
    });

    test('no meaningful insight → noClearTrend', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 300),
        _obs('b', daysAgo: 6, work: 280, rpe: 6),
      ]);
      expect(i.kind, InsightKind.noClearTrend);
      expect(i.suggestion, isNull);
    });
  });

  group('missing data only affects the conclusions that need it', () {
    test('missing RPE: pace observation stands, no effort-based review', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 285, rpe: null),
        _obs('b', daysAgo: 6, work: 284, rpe: null),
      ]);
      expect(i.kind, InsightKind.aheadOfTargets);
      expect(i.suggestsPaceReview, isFalse);
      expect(i.limitations.join(' '), contains('not rated'));
    });

    test('missing RPE never produces harderThanPrescribed', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 330, rpe: null),
        _obs('b', daysAgo: 6, work: 332, rpe: null),
      ]);
      expect(i.kind, isNot(InsightKind.harderThanPrescribed));
      // The pace evidence still supports a (pace-only) observation.
      expect(i.kind, InsightKind.behindTargets);
      expect(i.suggestsPaceReview, isFalse);
    });

    test('missing heart rate changes nothing (HR is context only)', () {
      final withHr = _eval([
        _obs('a', daysAgo: 2, work: 285, rpe: 4, hr: 165),
        _obs('b', daysAgo: 6, work: 286, rpe: 4, hr: 168),
      ]);
      final without = _eval([
        _obs('a', daysAgo: 2, work: 285, rpe: 4),
        _obs('b', daysAgo: 6, work: 286, rpe: 4),
      ]);
      expect(without.kind, withHr.kind);
      expect(without.interpretation, withHr.interpretation);
      expect(without.limitations, withHr.limitations);
    });

    test('missing weather: pace still counts, heat flagged as unassessed', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 285, rpe: 4, slowdown: null, temp: null),
        _obs('b', daysAgo: 6, work: 286, rpe: 4, slowdown: null, temp: null),
      ]);
      expect(i.kind, InsightKind.aheadOfTargets);
      expect(i.limitations.join(' '), contains('without weather data'));
    });

    test('hilly interval session without comparable GAP is not compared', () {
      final s = CoachingInsights.assess(
        _obs('a', work: 330, elev: 120, km: 8, continuous: false, gap: 290),
      );
      expect(s.hilly, isTrue);
      expect(s.signal, isNull);
      expect(s.paceUnavailable, PaceUnavailable.hillyWithoutGap);
    });

    test('hilly continuous session is compared on GAP', () {
      final s = CoachingInsights.assess(
        _obs('a', work: 330, elev: 120, km: 8, gap: 298),
      );
      expect(s.usedGap, isTrue);
      expect(s.signal, PaceSignal.onTarget);
    });

    test('RPE-only session contributes effort but no pace', () {
      final s = CoachingInsights.assess(_obs('a', target: null, rpe: 8));
      expect(s.paceUnavailable, PaceUnavailable.noTarget);
      expect(s.feltHard, isTrue);
    });
  });

  group('insufficient history', () {
    test('no sessions', () {
      final i = _eval(const []);
      expect(i.kind, InsightKind.insufficientData);
      expect(i.sessions, isEmpty);
    });

    test('one session', () {
      expect(_eval([_obs('a')]).kind, InsightKind.insufficientData);
    });

    test('sessions older than the window are ignored', () {
      final i = _eval([
        _obs('a', daysAgo: 25, work: 280, rpe: 4),
        _obs('b', daysAgo: 30, work: 281, rpe: 4),
      ]);
      expect(i.kind, InsightKind.insufficientData);
    });

    test('easy runs never qualify', () {
      final i = _eval([
        _obs('a', intent: WorkoutIntent.aerobicBase, work: 280),
        _obs('b', intent: WorkoutIntent.aerobicBase, work: 281),
      ]);
      expect(i.kind, InsightKind.insufficientData);
    });
  });

  group('window and determinism', () {
    test('at most 4 sessions, newest first, one per plan slot', () {
      final w = CoachingInsights.window([
        _obs('a', daysAgo: 1),
        _obs('a', daysAgo: 3), // same slot, older → dropped
        _obs('b', daysAgo: 4),
        _obs('c', daysAgo: 6),
        _obs('d', daysAgo: 8),
        _obs('e', daysAgo: 10),
      ], now: _now);
      expect(w.map((o) => o.sessionKey), ['a', 'b', 'c', 'd']);
      expect(w.first.date, _now.subtract(const Duration(days: 1)));
    });

    test('repeated evaluation of the same data is identical', () {
      final input = [
        _obs('a', daysAgo: 2, work: 285, rpe: 4, slowdown: null),
        _obs('b', daysAgo: 6, work: 287, rpe: null),
        _obs('c', daysAgo: 10, work: 284, rpe: 4),
      ];
      final first = _eval(input);
      final second = _eval(input);
      final shuffled = _eval(input.reversed.toList());
      for (final other in [second, shuffled]) {
        expect(other.kind, first.kind);
        expect(other.fingerprint, first.fingerprint);
        expect(other.interpretation, first.interpretation);
        expect(other.limitations, first.limitations);
        expect(other.suggestion, first.suggestion);
      }
    });

    test('fingerprint changes when the evidence changes', () {
      final a = _eval([
        _obs('a', work: 285, rpe: 4),
        _obs('b', work: 286, rpe: 4),
      ]);
      final b = _eval([
        _obs('a', work: 285, rpe: 4),
        _obs('b', work: 286, rpe: 4),
        _obs('c', daysAgo: 1, work: 284, rpe: 4),
      ]);
      expect(a.kind, b.kind);
      expect(a.fingerprint, isNot(b.fingerprint));
    });
  });
}
