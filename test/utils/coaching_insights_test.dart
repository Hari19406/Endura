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

/// An easy run `daysAgo` days back against a 6:00–6:30/km range, flat.
EasyRunObservation _easy(
  String key, {
  int daysAgo = 1,
  double? pace = 375,
  double? gap,
  double km = 6,
  double elev = 0,
  WorkoutIntent intent = WorkoutIntent.aerobicBase,
}) => EasyRunObservation(
  sessionKey: key,
  date: _now.subtract(Duration(days: daysAgo)),
  intent: intent,
  workoutName: 'Easy $key',
  targetPaceMinSecPerKm: 360,
  targetPaceMaxSecPerKm: 390,
  workPaceSecPerKm: pace,
  gapPaceSecPerKm: gap,
  distanceKm: km,
  elevationGainM: elev,
  rpe: null,
);

CoachingInsight _all({
  List<QualitySessionObservation> quality = const [],
  List<EasyRunObservation> easy = const [],
  PlanAdherence? adherence,
  UpcomingRun? next,
}) => CoachingInsights.evaluateAll(
  CoachingInputs(
    quality: quality,
    easy: easy,
    adherence: adherence,
    nextRun: next,
  ),
  now: _now,
);

void main() {
  group('evaluateAll — easy runs', () {
    test('repeatedly quicker than the easy range → easyTooFast', () {
      final i = _all(
        easy: [
          _easy('a', daysAgo: 1, pace: 330),
          _easy('b', daysAgo: 3, pace: 335),
          _easy('c', daysAgo: 5, pace: 372),
        ],
      );
      expect(i.kind, InsightKind.easyTooFast);
      expect(i.interpretation, contains('2 of your last 3 easy runs'));
      expect(i.easyRuns, hasLength(3));
      expect(i.easyRuns.first.deltaSecPerKm, -30);
    });

    test('long runs count as easy runs', () {
      final i = _all(
        easy: [
          _easy('a', pace: 330, intent: WorkoutIntent.endurance),
          _easy('b', daysAgo: 4, pace: 332, intent: WorkoutIntent.endurance),
        ],
      );
      expect(i.kind, InsightKind.easyTooFast);
    });

    test('inside the range (or slower) → easyOnTarget', () {
      final i = _all(
        easy: [_easy('a', pace: 370), _easy('b', daysAgo: 3, pace: 420)],
      );
      expect(i.kind, InsightKind.easyOnTarget);
      expect(i.suggestion, isNull);
    });

    test('within the 10 s/km tolerance is not too fast', () {
      final s = CoachingInsights.assessEasy(_easy('a', pace: 352));
      expect(s.signal, EasyPaceSignal.inRange);
    });

    test('one fast, one easy → no easy finding', () {
      final i = _all(
        easy: [_easy('a', pace: 330), _easy('b', daysAgo: 3, pace: 375)],
      );
      expect(i.kind, InsightKind.insufficientData);
    });

    test('hilly run uses GAP, or is not compared without it', () {
      final withGap = CoachingInsights.assessEasy(
        _easy('a', pace: 400, gap: 330, elev: 90),
      );
      expect(withGap.usedGap, isTrue);
      expect(withGap.signal, EasyPaceSignal.tooFast);
      final noGap = CoachingInsights.assessEasy(
        _easy('a', pace: 330, elev: 90),
      );
      expect(noGap.signal, isNull);
    });
  });

  group('evaluateAll — consistency', () {
    test('80%+ of planned runs done → consistent', () {
      final i = _all(adherence: const PlanAdherence(planned: 5, completed: 4));
      expect(i.kind, InsightKind.consistent);
      expect(i.interpretation, contains('4 of your 5 planned runs'));
    });

    test('every planned run done gets its own line', () {
      final i = _all(adherence: const PlanAdherence(planned: 4, completed: 4));
      expect(i.interpretation, contains("haven't missed"));
    });

    test('a low count is never shown as a miss', () {
      final i = _all(adherence: const PlanAdherence(planned: 6, completed: 2));
      expect(i.kind, InsightKind.insufficientData);
    });

    test('too few planned runs to call it', () {
      final i = _all(adherence: const PlanAdherence(planned: 2, completed: 2));
      expect(i.kind, InsightKind.insufficientData);
    });
  });

  group('evaluateAll — priority', () {
    final fastEasy = [_easy('a', pace: 330), _easy('b', daysAgo: 3, pace: 331)];

    test('feeling hard beats easy runs too fast', () {
      final i = _all(
        quality: [_obs('q1', rpe: 8), _obs('q2', daysAgo: 6, rpe: 9)],
        easy: fastEasy,
      );
      expect(i.kind, InsightKind.harderThanPrescribed);
    });

    test('easy runs too fast beat a quality pace trend', () {
      final i = _all(
        quality: [
          _obs('q1', work: 285, rpe: 4),
          _obs('q2', daysAgo: 6, work: 286, rpe: 4),
        ],
        easy: fastEasy,
      );
      expect(i.kind, InsightKind.easyTooFast);
    });

    test('a quality pace trend beats easy runs on target and consistency', () {
      final i = _all(
        quality: [
          _obs('q1', work: 285, rpe: 4),
          _obs('q2', daysAgo: 6, work: 286, rpe: 4),
        ],
        easy: [_easy('a'), _easy('b', daysAgo: 3)],
        adherence: const PlanAdherence(planned: 5, completed: 5),
      );
      expect(i.kind, InsightKind.aheadOfTargets);
    });

    test('consistency beats an inconclusive quality read', () {
      final i = _all(
        quality: [
          _obs('q1', work: 280, rpe: 4),
          _obs('q2', daysAgo: 6, work: 320, rpe: 7),
        ],
        adherence: const PlanAdherence(planned: 4, completed: 4),
      );
      expect(i.kind, InsightKind.consistent);
    });

    test('an inconclusive quality read beats building', () {
      final i = _all(
        quality: [
          _obs('q1', work: 280, rpe: 4),
          _obs('q2', daysAgo: 6, work: 320, rpe: 7),
        ],
      );
      expect(i.kind, InsightKind.mixedSignals);
    });
  });

  group('evaluateAll — building the picture', () {
    final next = UpcomingRun(
      date: DateTime(2026, 10, 14),
      workoutName: 'Easy Run',
    );

    test('nothing logged: welcome copy, 0 of 2, next run, no repetition', () {
      final i = _all(next: next);
      expect(i.kind, InsightKind.insufficientData);
      expect(i.interpretation, startsWith("We're getting to know"));
      expect(i.suggestion, isNull);
      expect(i.progressLogged, 0);
      expect(i.progressNeeded, 2);
      expect(i.nextRun, same(next));
      expect(i.interpretation, isNot(contains('Endura')));
    });

    test('one run logged: progress moves', () {
      final i = _all(easy: [_easy('a')]);
      expect(i.progressLogged, 1);
      expect(i.interpretation, startsWith('Nice start'));
    });

    test('no count once a rule is full but nothing was found', () {
      final i = _all(
        easy: [_easy('a', pace: 330), _easy('b', daysAgo: 3, pace: 375)],
      );
      expect(i.kind, InsightKind.insufficientData);
      expect(i.progressLogged, isNull);
      expect(i.interpretation, contains('still getting a clear read'));
    });
  });

  group('trends', () {
    test('consistent improvement across qualifying sessions', () {
      final i = _eval([
        _obs('a', daysAgo: 2, work: 285, rpe: 4),
        _obs('b', daysAgo: 6, work: 287, rpe: 5),
        _obs('c', daysAgo: 10, work: 284, rpe: 4),
      ]);
      expect(i.kind, InsightKind.aheadOfTargets);
      expect(i.suggestsPaceReview, isTrue);
      expect(i.suggestion, contains('may be ready for a review'));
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
      expect(i.suggestion, contains("Let's see how the next one feels"));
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
      expect(i.limitations.join(' '), contains('no weather data'));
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
