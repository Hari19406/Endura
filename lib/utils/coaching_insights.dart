// lib/utils/coaching_insights.dart
//
// Coaching Insights V1 — a READ-ONLY interpretation of the athlete's recent
// plan quality sessions (threshold / VO2max / race-specific): how their work
// pace compared with the prescribed target, how hard they rated the effort,
// and what conditions (heat, hills) qualify that evidence.
//
// Pure and deterministic: no Flutter, database, preferences or engine state.
// The caller ([CoachingInsightsLoader]) assembles [QualitySessionObservation]s
// from existing data; this file only interprets them. Nothing here writes
// EngineMemory, vDOT, pending nudges, paces or the plan — a suggested pace
// review is a recommendation the athlete reads, never an applied change.
//
// Thresholds below are PROVISIONAL (not physiologically validated) and mirror
// the decision proposal (docs/advanced_coaching_intelligence/
// decision_proposal.md, D3.1 / D9).
library;

import '../engines/config/workout_template_library.dart' show WorkoutIntent;

/// One completed, plan-linked quality session, reduced to the facts the
/// interpretation needs. Every optional field is null when the data was not
/// recorded — never defaulted.
class QualitySessionObservation {
  /// Stable identity of the plan slot (`<planId>::w<week>::d<weekday>`).
  final String sessionKey;
  final DateTime date;
  final WorkoutIntent intent;
  final String workoutName;

  /// Midpoint of the prescribed work-pace range (s/km). Null when the session
  /// was RPE-only (no pace target).
  final int? targetPaceSecPerKm;

  /// Work pace (s/km) from [WorkPaceCalculator] — reps only for interval
  /// sessions, whole-run for continuous ones. Null when it can't be derived.
  final double? workPaceSecPerKm;

  /// Whole-run grade-adjusted pace (s/km). Null when not recorded.
  final double? gapPaceSecPerKm;

  /// True when the session is one continuous effort (no recovery structure),
  /// so a whole-run GAP is comparable with its target.
  final bool isContinuous;

  final double distanceKm;

  /// Main-set elevation gain (m). 0 for runs recorded before it existed.
  final double elevationGainM;

  /// Athlete's 1–10 rating. Null when not rated.
  final int? rpe;

  /// Average heart rate — context only, never interpreted.
  final int? avgHeartRate;

  /// WeatherScaler slowdown % for the conditions the run was done in. Null
  /// when the run has no stored weather.
  final double? heatSlowdownPercent;

  /// Air temperature (°C), for the explanation only. Null without weather.
  final double? tempC;

  const QualitySessionObservation({
    required this.sessionKey,
    required this.date,
    required this.intent,
    required this.workoutName,
    required this.targetPaceSecPerKm,
    required this.workPaceSecPerKm,
    required this.gapPaceSecPerKm,
    required this.isContinuous,
    required this.distanceKm,
    required this.elevationGainM,
    required this.rpe,
    required this.avgHeartRate,
    required this.heatSlowdownPercent,
    required this.tempC,
  });
}

enum PaceSignal { faster, onTarget, slower }

/// Why a session's pace could not be compared with its target.
enum PaceUnavailable { noTarget, noPaceData, hillyWithoutGap }

/// One session after interpretation — what the card lists as evidence.
class AssessedSession {
  final QualitySessionObservation observation;

  /// Pace compared with the target (work pace, or GAP on a hilly continuous
  /// run). Null when [paceUnavailable] is set.
  final double? comparedPaceSecPerKm;
  final bool usedGap;

  /// Compared minus target, s/km. Positive = slower than target.
  final double? deltaSecPerKm;
  final PaceSignal? signal;
  final PaceUnavailable? paceUnavailable;
  final bool heatAffected;
  final bool hilly;

  /// RPE ≥ 8, or slower than target at RPE ≥ 7. Null when unrated.
  final bool? feltHard;

  const AssessedSession({
    required this.observation,
    required this.comparedPaceSecPerKm,
    required this.usedGap,
    required this.deltaSecPerKm,
    required this.signal,
    required this.paceUnavailable,
    required this.heatAffected,
    required this.hilly,
    required this.feltHard,
  });

  bool get isRated => observation.rpe != null;
  bool get feltComfortable =>
      (observation.rpe ?? 99) <= CoachingInsights.comfortableRpeMax;

  /// A slower-than-target session in heat is not counted as a slower signal.
  bool get countsAsSlower => signal == PaceSignal.slower && !heatAffected;
}

enum InsightKind {
  /// Fewer than two sessions with usable pace or effort evidence.
  insufficientData,

  /// Faster and slower signals in the same window — no conclusion.
  mixedSignals,

  /// Repeated sessions rated hard (observation only).
  harderThanPrescribed,

  /// Repeated sessions faster than target, none slower.
  aheadOfTargets,

  /// Repeated sessions slower than target (outside heat), none faster.
  /// Pace observation only — no change is suggested from pace alone.
  behindTargets,

  /// Sessions consistently at target.
  onTarget,

  /// Enough evidence, but no pattern worth calling out.
  noClearTrend,
}

class CoachingInsight {
  final InsightKind kind;

  /// The evidence window, newest first.
  final List<AssessedSession> sessions;

  /// One-sentence interpretation of what the evidence shows.
  final String interpretation;

  /// What is missing, unreliable or conflicting — deterministic order.
  final List<String> limitations;

  /// Optional next step. Never a plan change.
  final String? suggestion;

  /// True when [suggestion] is a pace-review recommendation.
  final bool suggestsPaceReview;

  const CoachingInsight({
    required this.kind,
    required this.sessions,
    required this.interpretation,
    required this.limitations,
    required this.suggestion,
    this.suggestsPaceReview = false,
  });

  /// Identity of this insight: the conclusion plus the exact sessions behind
  /// it. Unchanged evidence → unchanged fingerprint, so the UI can avoid
  /// presenting the same insight as a new discovery.
  String get fingerprint =>
      '${kind.name}|${(sessions.map((s) => s.observation.sessionKey).toList()..sort()).join(',')}';
}

class CoachingInsights {
  const CoachingInsights._();

  // ── Provisional thresholds (not physiologically validated) ──────────────
  /// Same tolerance EngineRuntime's vDOT calibration uses.
  static const double paceToleranceSecPerKm = 10;

  /// WeatherScaler slowdown at or above which a session is heat-affected.
  static const double heatSlowdownPercent = 2.0;

  /// Elevation gain per km at or above which a route counts as hilly.
  static const double hillyMetresPerKm = 10;

  static const int windowDays = 21;
  static const int maxSessions = 4;
  static const int minSessions = 2;

  static const int comfortableRpeMax = 5;
  static const int hardRpeMin = 8;
  static const int strainedRpeMin = 7;

  /// Quality intents whose pace can be judged against a target.
  static const Set<WorkoutIntent> qualityIntents = {
    WorkoutIntent.threshold,
    WorkoutIntent.vo2max,
    WorkoutIntent.raceSpecific,
  };

  /// The evidence window: quality sessions in the last [windowDays] days,
  /// newest first, at most [maxSessions], one per plan slot.
  static List<QualitySessionObservation> window(
    Iterable<QualitySessionObservation> all, {
    required DateTime now,
  }) {
    final from = now.subtract(const Duration(days: windowDays));
    final bySlot = <String, QualitySessionObservation>{};
    for (final o in all) {
      if (!qualityIntents.contains(o.intent)) continue;
      if (o.date.isBefore(from) || o.date.isAfter(now)) continue;
      final existing = bySlot[o.sessionKey];
      if (existing == null || o.date.isAfter(existing.date)) {
        bySlot[o.sessionKey] = o;
      }
    }
    final list = bySlot.values.toList()
      ..sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : a.sessionKey.compareTo(b.sessionKey);
      });
    return list.take(maxSessions).toList();
  }

  static AssessedSession assess(QualitySessionObservation o) {
    final hilly =
        o.distanceKm > 0 && o.elevationGainM / o.distanceKm >= hillyMetresPerKm;
    final heat = (o.heatSlowdownPercent ?? 0) >= heatSlowdownPercent;

    double? compared;
    var usedGap = false;
    PaceUnavailable? unavailable;
    final target = o.targetPaceSecPerKm;
    if (target == null) {
      unavailable = PaceUnavailable.noTarget;
    } else if (hilly) {
      if (o.isContinuous && o.gapPaceSecPerKm != null) {
        compared = o.gapPaceSecPerKm;
        usedGap = true;
      } else {
        unavailable = PaceUnavailable.hillyWithoutGap;
      }
    } else if (o.workPaceSecPerKm == null) {
      unavailable = PaceUnavailable.noPaceData;
    } else {
      compared = o.workPaceSecPerKm;
    }

    double? delta;
    PaceSignal? signal;
    if (compared != null && target != null) {
      delta = compared - target;
      signal = delta <= -paceToleranceSecPerKm
          ? PaceSignal.faster
          : delta >= paceToleranceSecPerKm
          ? PaceSignal.slower
          : PaceSignal.onTarget;
    }

    final rpe = o.rpe;
    final bool? feltHard = rpe == null
        ? null
        : rpe >= hardRpeMin ||
              (signal == PaceSignal.slower && rpe >= strainedRpeMin);

    return AssessedSession(
      observation: o,
      comparedPaceSecPerKm: compared,
      usedGap: usedGap,
      deltaSecPerKm: delta,
      signal: signal,
      paceUnavailable: unavailable,
      heatAffected: heat,
      hilly: hilly,
      feltHard: feltHard,
    );
  }

  /// Interpret [all] observations as of [now]. Pure: the same inputs always
  /// produce the same insight.
  static CoachingInsight evaluate(
    Iterable<QualitySessionObservation> all, {
    required DateTime now,
  }) {
    final sessions = window(all, now: now).map(assess).toList();

    final faster = sessions
        .where((s) => s.signal == PaceSignal.faster)
        .toList();
    final slower = sessions.where((s) => s.countsAsSlower).toList();
    final onTarget = sessions
        .where((s) => s.signal == PaceSignal.onTarget)
        .toList();
    final pacedCount = faster.length + slower.length + onTarget.length;
    final rated = sessions.where((s) => s.isRated).toList();
    // Hard sessions in heat are context, not evidence of the workout itself.
    final hard = rated
        .where((s) => s.feltHard == true && !s.heatAffected)
        .toList();
    final limitations = _limitations(sessions);

    CoachingInsight build(
      InsightKind kind,
      String interpretation, {
      String? suggestion,
      bool paceReview = false,
    }) => CoachingInsight(
      kind: kind,
      sessions: sessions,
      interpretation: interpretation,
      limitations: limitations,
      suggestion: suggestion,
      suggestsPaceReview: paceReview,
    );

    // 1 — not enough evidence for any conclusion.
    if (pacedCount < minSessions && rated.length < minSessions) {
      // Copy mirrors the rule above exactly: $minSessions rated qualifying
      // sessions inside the $windowDays-day window always leave this state.
      return build(
        InsightKind.insufficientData,
        'Complete a tempo or interval workout from your plan and rate your '
        'effort afterward. As you build a training history, Endura will start '
        'identifying meaningful patterns in your performance.',
        suggestion:
            'Complete and rate at least $minSessions tempo or interval '
            'sessions from your plan within ${windowDays ~/ 7} weeks to unlock '
            'your first coaching insight.',
      );
    }

    // 2 — conflicting pace signals: report, don't conclude.
    if (faster.isNotEmpty && slower.isNotEmpty) {
      return build(
        InsightKind.mixedSignals,
        'Recent sessions point in different directions — '
        '${faster.length} faster and ${slower.length} slower than target.',
        suggestion:
            'No conclusion yet. A few more sessions will show which way '
            'things are heading.',
      );
    }

    // 3 — repeatedly hard (effort-based: needs RPE, ignores sessions in heat).
    if (hard.length >= minSessions) {
      final mostlyFast =
          hard.where((s) => s.signal == PaceSignal.faster).length * 2 >
          hard.length;
      return build(
        InsightKind.harderThanPrescribed,
        mostlyFast
            ? '${hard.length} recent quality sessions felt hard, and they were '
                  'run faster than the target pace.'
            : '${hard.length} recent quality sessions felt harder than planned.',
        suggestion: mostlyFast
            ? 'Running closer to the target pace may make these sessions feel '
                  'more manageable. Worth watching how the next one feels.'
            : 'Worth watching how the next quality session feels. Keeping easy '
                  'runs truly easy helps quality days.',
      );
    }

    // 4 — repeatedly faster than target, nothing slower.
    if (faster.length >= minSessions && slower.isEmpty) {
      final comfortableFast = faster.where((s) => s.feltComfortable).length;
      final unratedFast = faster.where((s) => !s.isRated).length;
      final paceReview = comfortableFast >= minSessions;
      return build(
        InsightKind.aheadOfTargets,
        '${faster.length} recent quality sessions were faster than the '
        'target pace${paceReview ? ' at a comfortable effort' : ''}.',
        suggestion: paceReview
            ? 'If this continues, your training paces may be worth reviewing.'
            : unratedFast > 0
            ? 'Rate how sessions feel after each run so effort can be judged '
                  'alongside pace.'
            : 'Effort was not comfortable on all of them — keep an eye on '
                  'whether the faster pace is sustainable.',
        paceReview: paceReview,
      );
    }

    // 5 — repeatedly slower than target (heat excluded), nothing faster.
    if (slower.length >= minSessions && faster.isEmpty) {
      return build(
        InsightKind.behindTargets,
        '${slower.length} recent quality sessions were slower than the target '
        'pace.',
        suggestion:
            'Worth watching. Terrain, conditions and tiredness all affect pace, '
            'so no change is suggested from pace alone.',
      );
    }

    // 6 — consistently on target.
    if (onTarget.length >= minSessions &&
        onTarget.length > faster.length + slower.length) {
      return build(
        InsightKind.onTarget,
        '${onTarget.length} of your recent quality sessions were on target pace.',
        suggestion: null,
      );
    }

    return build(
      InsightKind.noClearTrend,
      'No clear pattern in your recent quality sessions — nothing stands out '
      'either way.',
      suggestion: null,
    );
  }

  static List<String> _limitations(List<AssessedSession> s) {
    String n(int count, String one) => count == 1 ? '1 $one' : '$count ${one}s';
    final out = <String>[];

    final unrated = s.where((x) => !x.isRated).length;
    if (unrated > 0) {
      out.add(
        '${n(unrated, 'session')} not rated — effort not assessed there.',
      );
    }
    final heat = s.where((x) => x.heatAffected).length;
    if (heat > 0) {
      out.add(
        '${n(heat, 'session')} in hot conditions — a slower pace or higher '
        'effort there is not counted against you.',
      );
    }
    final noWeather = s
        .where((x) => x.observation.heatSlowdownPercent == null)
        .length;
    if (noWeather > 0) {
      out.add(
        '${n(noWeather, 'session')} without weather data — heat not assessed.',
      );
    }
    final hillyNoGap = s
        .where((x) => x.paceUnavailable == PaceUnavailable.hillyWithoutGap)
        .length;
    if (hillyNoGap > 0) {
      out.add(
        '${n(hillyNoGap, 'session')} on a hilly route without a comparable '
        'grade-adjusted pace — pace not compared.',
      );
    }
    final noTarget = s
        .where((x) => x.paceUnavailable == PaceUnavailable.noTarget)
        .length;
    if (noTarget > 0) {
      out.add(
        '${n(noTarget, 'session')} prescribed by effort only — no pace target.',
      );
    }
    final noPace = s
        .where((x) => x.paceUnavailable == PaceUnavailable.noPaceData)
        .length;
    if (noPace > 0) {
      out.add('${n(noPace, 'session')} without usable pace data.');
    }
    return out;
  }
}
