// lib/utils/coaching_insights.dart
//
// Coaching Insights — a READ-ONLY interpretation of the athlete's recent plan
// runs:
//   • quality sessions (threshold / VO2max / race-specific): how their work
//     pace compared with the prescribed target, how hard they rated the
//     effort, and what conditions (heat, hills) qualify that evidence;
//   • easy and long runs: whether they stayed inside their easy pace range;
//   • consistency: how many planned runs were done in the last two weeks.
// [CoachingInsights.evaluateAll] picks the single most useful finding.
//
// Copy speaks as "we" (the app talking to the runner), never a named coach.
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

/// One completed, plan-linked easy or long run with a pace range. RPE-only
/// days (e.g. walk/run) have no range and are never turned into one.
class EasyRunObservation {
  /// Stable identity of the plan slot (`<planId>::w<week>::d<weekday>`).
  final String sessionKey;
  final DateTime date;
  final WorkoutIntent intent;
  final String workoutName;

  /// Prescribed pace range (s/km); min is the fast end.
  final int targetPaceMinSecPerKm;
  final int targetPaceMaxSecPerKm;

  /// Whole-run pace (s/km). Null when it can't be derived.
  final double? workPaceSecPerKm;

  /// Whole-run grade-adjusted pace (s/km). Null when not recorded.
  final double? gapPaceSecPerKm;

  final double distanceKm;
  final double elevationGainM;

  /// Athlete's 1–10 rating — context only. Null when not rated.
  final int? rpe;

  const EasyRunObservation({
    required this.sessionKey,
    required this.date,
    required this.intent,
    required this.workoutName,
    required this.targetPaceMinSecPerKm,
    required this.targetPaceMaxSecPerKm,
    required this.workPaceSecPerKm,
    required this.gapPaceSecPerKm,
    required this.distanceKm,
    required this.elevationGainM,
    required this.rpe,
  });
}

/// Planned vs done runs over the last [CoachingInsights.adherenceDays] days
/// (today counts only once it's done).
class PlanAdherence {
  final int planned;
  final int completed;

  const PlanAdherence({required this.planned, required this.completed});
}

/// The next planned, not-yet-done run — shown while we build the picture.
class UpcomingRun {
  final DateTime date;
  final String workoutName;

  const UpcomingRun({required this.date, required this.workoutName});
}

/// Everything [CoachingInsights.evaluateAll] reads.
class CoachingInputs {
  final List<QualitySessionObservation> quality;
  final List<EasyRunObservation> easy;
  final PlanAdherence? adherence;
  final UpcomingRun? nextRun;

  /// True when today is a planned rest day.
  final bool restToday;

  const CoachingInputs({
    this.quality = const [],
    this.easy = const [],
    this.adherence,
    this.nextRun,
    this.restToday = false,
  });
}

enum EasyPaceSignal { tooFast, inRange, slower }

/// One easy/long run after interpretation.
class AssessedEasyRun {
  final EasyRunObservation observation;

  /// Pace compared with the range (whole-run, or GAP on a hilly run). Null
  /// when it could not be compared.
  final double? comparedPaceSecPerKm;
  final bool usedGap;

  /// Distance outside the range, s/km: negative = faster than the fast end,
  /// positive = slower than the slow end, 0 inside it.
  final double? deltaSecPerKm;
  final EasyPaceSignal? signal;
  final bool hilly;

  const AssessedEasyRun({
    required this.observation,
    required this.comparedPaceSecPerKm,
    required this.usedGap,
    required this.deltaSecPerKm,
    required this.signal,
    required this.hilly,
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

  /// Repeated easy/long runs faster than their easy range.
  easyTooFast,

  /// Easy/long runs staying inside (or below) their easy range.
  easyOnTarget,

  /// Most planned runs in the last two weeks were done.
  consistent,
}

class CoachingInsight {
  final InsightKind kind;

  /// The quality-session evidence window, newest first.
  final List<AssessedSession> sessions;

  /// The easy/long-run evidence window, newest first (easy kinds only).
  final List<AssessedEasyRun> easyRuns;

  /// Building state only: how far along the first insight is. Null when
  /// there's nothing honest to count.
  final int? progressLogged;
  final int? progressNeeded;

  /// Building state only: the next planned run.
  final UpcomingRun? nextRun;

  /// Building state only: today is a planned rest day.
  final bool restToday;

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
    this.easyRuns = const [],
    this.progressLogged,
    this.progressNeeded,
    this.nextRun,
    this.restToday = false,
  });

  /// Identity of this insight: the conclusion plus the exact sessions behind
  /// it. Unchanged evidence → unchanged fingerprint, so the UI can avoid
  /// presenting the same insight as a new discovery. [InsightKind.consistent]
  /// has no session evidence, so it is one finding however the count moves.
  String get fingerprint {
    final keys = [
      ...sessions.map((s) => s.observation.sessionKey),
      ...easyRuns.map((s) => s.observation.sessionKey),
    ]..sort();
    return '${kind.name}|${keys.join(',')}';
  }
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

  /// Easy and long runs, judged against their easy pace range.
  static const Set<WorkoutIntent> easyIntents = {
    WorkoutIntent.aerobicBase,
    WorkoutIntent.endurance,
  };

  /// Consistency window and the bar for calling it out (positive only — a
  /// low count may just be unlinked runs, so it is never shown as a miss).
  static const int adherenceDays = 14;
  static const int adherenceMinPlanned = 3;
  static const double adherenceMinRatio = 0.8;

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

    // 1 — not enough evidence for any conclusion. [evaluateAll] replaces this
    // with the building state; the copy here only covers quality sessions.
    if (pacedCount < minSessions && rated.length < minSessions) {
      return build(
        InsightKind.insufficientData,
        'We need a couple of tempo or interval sessions before we can read '
        'your pace trend.',
      );
    }

    // 2 — conflicting pace signals: report, don't conclude.
    if (faster.isNotEmpty && slower.isNotEmpty) {
      return build(
        InsightKind.mixedSignals,
        'Your recent quality sessions are pulling in different directions — '
        '${faster.length} faster and ${slower.length} slower than target.',
        suggestion:
            "We'll hold off on calling it until a few more sessions show "
            'which way things are heading.',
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
            ? 'Your last ${hard.length} quality sessions felt hard — and you '
                  'ran them faster than target.'
            : "Your last ${hard.length} quality sessions felt harder than we'd "
                  'planned.',
        suggestion: mostlyFast
            ? 'Try sitting right on the target pace next time. It should feel '
                  "more controlled, and you'll still get the work in."
            : "Let's see how the next one feels. Keeping your easy runs truly "
                  'easy is the best way to arrive fresh.',
      );
    }

    // 4 — repeatedly faster than target, nothing slower.
    if (faster.length >= minSessions && slower.isEmpty) {
      final comfortableFast = faster.where((s) => s.feltComfortable).length;
      final unratedFast = faster.where((s) => !s.isRated).length;
      final paceReview = comfortableFast >= minSessions;
      return build(
        InsightKind.aheadOfTargets,
        "You've beaten your target pace on ${faster.length} recent quality "
        "sessions${paceReview ? ' — and it felt comfortable' : ''}.",
        suggestion: paceReview
            ? 'If this keeps up, your training paces may be ready for a '
                  'review.'
            : unratedFast > 0
            ? 'Rate how each run felt so we can tell whether that pace is '
                  'comfortable or a stretch.'
            : "Some of those felt tough, so let's see if the faster pace "
                  'holds.',
        paceReview: paceReview,
      );
    }

    // 5 — repeatedly slower than target (heat excluded), nothing faster.
    if (slower.length >= minSessions && faster.isEmpty) {
      return build(
        InsightKind.behindTargets,
        '${slower.length} recent quality sessions came in slower than target.',
        suggestion:
            'Not a worry yet — terrain, weather and tiredness all play a '
            "part. We won't change anything based on pace alone.",
      );
    }

    // 6 — consistently on target.
    if (onTarget.length >= minSessions &&
        onTarget.length > faster.length + slower.length) {
      return build(
        InsightKind.onTarget,
        "You've hit target pace on ${onTarget.length} of your recent quality "
        'sessions. Right where we want you.',
        suggestion: null,
      );
    }

    return build(
      InsightKind.noClearTrend,
      'Nothing stands out in your recent quality sessions — steady work.',
      suggestion: null,
    );
  }

  // ── Easy and long runs ───────────────────────────────────────────────────

  /// Easy/long runs in the last [windowDays] days, newest first, at most
  /// [maxSessions], one per plan slot.
  static List<EasyRunObservation> easyWindow(
    Iterable<EasyRunObservation> all, {
    required DateTime now,
  }) {
    final from = now.subtract(const Duration(days: windowDays));
    final bySlot = <String, EasyRunObservation>{};
    for (final o in all) {
      if (!easyIntents.contains(o.intent)) continue;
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

  static AssessedEasyRun assessEasy(EasyRunObservation o) {
    final hilly =
        o.distanceKm > 0 && o.elevationGainM / o.distanceKm >= hillyMetresPerKm;
    final double? compared = hilly ? o.gapPaceSecPerKm : o.workPaceSecPerKm;

    double? delta;
    EasyPaceSignal? signal;
    if (compared != null) {
      final fastEdge = o.targetPaceMinSecPerKm - paceToleranceSecPerKm;
      final slowEdge = o.targetPaceMaxSecPerKm + paceToleranceSecPerKm;
      if (compared <= fastEdge) {
        signal = EasyPaceSignal.tooFast;
        delta = compared - o.targetPaceMinSecPerKm;
      } else if (compared >= slowEdge) {
        signal = EasyPaceSignal.slower;
        delta = compared - o.targetPaceMaxSecPerKm;
      } else {
        signal = EasyPaceSignal.inRange;
        delta = 0;
      }
    }

    return AssessedEasyRun(
      observation: o,
      comparedPaceSecPerKm: compared,
      usedGap: hilly && compared != null,
      deltaSecPerKm: delta,
      signal: signal,
      hilly: hilly,
    );
  }

  /// Easy-run finding, or null when there's no clear one.
  static CoachingInsight? _evaluateEasy(List<AssessedEasyRun> runs) {
    final assessed = runs.where((r) => r.signal != null).toList();
    if (assessed.length < minSessions) return null;
    final tooFast = assessed
        .where((r) => r.signal == EasyPaceSignal.tooFast)
        .length;

    final hillyNoGap = runs.where((r) => r.hilly && r.signal == null).length;
    final limitations = [
      if (hillyNoGap > 0)
        '${hillyNoGap == 1 ? '1 run was' : '$hillyNoGap runs were'} on a '
            "hilly route without grade-adjusted pace, so we didn't compare "
            '${hillyNoGap == 1 ? 'it' : 'them'}.',
    ];

    if (tooFast >= minSessions && tooFast * 2 > assessed.length) {
      return CoachingInsight(
        kind: InsightKind.easyTooFast,
        sessions: const [],
        easyRuns: runs,
        interpretation:
            '$tooFast of your last ${assessed.length} easy runs were quicker '
            'than your easy pace range.',
        limitations: limitations,
        suggestion:
            'Slowing these down builds your aerobic base and keeps your legs '
            'fresh for the harder days.',
      );
    }
    if (tooFast == 0) {
      return CoachingInsight(
        kind: InsightKind.easyOnTarget,
        sessions: const [],
        easyRuns: runs,
        interpretation:
            'Your last ${assessed.length} easy runs stayed nice and easy. '
            "That's exactly how base fitness gets built.",
        limitations: limitations,
        suggestion: null,
      );
    }
    return null;
  }

  // ── Combined ─────────────────────────────────────────────────────────────

  /// The single most useful insight across quality sessions, easy runs and
  /// consistency. Pure: the same inputs always produce the same insight.
  ///
  /// Order: feeling hard (a caution) → easy runs too fast → a quality pace
  /// trend → easy runs on target → consistency → an inconclusive quality read
  /// → building the picture.
  static CoachingInsight evaluateAll(
    CoachingInputs inputs, {
    required DateTime now,
  }) {
    final quality = evaluate(inputs.quality, now: now);
    final easyRuns = easyWindow(inputs.easy, now: now).map(assessEasy).toList();
    final easy = _evaluateEasy(easyRuns);
    final adherence = inputs.adherence;
    final consistent =
        adherence != null &&
        adherence.planned >= adherenceMinPlanned &&
        adherence.completed >= adherence.planned * adherenceMinRatio;

    if (quality.kind == InsightKind.harderThanPrescribed) return quality;
    if (easy?.kind == InsightKind.easyTooFast) return easy!;
    if (const {
      InsightKind.aheadOfTargets,
      InsightKind.behindTargets,
      InsightKind.onTarget,
    }.contains(quality.kind)) {
      return quality;
    }
    if (easy != null) return easy;
    if (adherence != null && consistent) {
      final all = adherence.completed >= adherence.planned;
      return CoachingInsight(
        kind: InsightKind.consistent,
        sessions: const [],
        interpretation: all
            ? "You haven't missed a planned run in the last two weeks."
            : "You've done ${adherence.completed} of your "
                  '${adherence.planned} planned runs in the last two weeks.',
        limitations: const [],
        suggestion:
            'That kind of consistency is what builds fitness. Keep it going.',
      );
    }
    if (quality.kind != InsightKind.insufficientData) return quality;

    // Building the picture. Progress is the furthest any single rule has got
    // towards a first finding; once that's "full" without a finding, a count
    // would mislead, so it's dropped.
    final qualitySessions = window(inputs.quality, now: now).map(assess);
    final qualityCounted = [
      qualitySessions.where((s) => s.signal != null).length,
      qualitySessions.where((s) => s.isRated).length,
    ].reduce((a, b) => a > b ? a : b);
    final easyCounted = easyRuns.where((r) => r.signal != null).length;
    final logged = [
      qualityCounted,
      easyCounted,
      adherence?.completed ?? 0,
    ].reduce((a, b) => a > b ? a : b);
    final showProgress = logged < minSessions;

    return CoachingInsight(
      kind: InsightKind.insufficientData,
      sessions: const [],
      interpretation: logged == 0
          ? "We're getting to know your running. Log a couple of runs from "
                "your plan and we'll start pointing out what's working."
          : showProgress
          ? "Nice start. A run or two more from your plan and we'll have our "
                'first read on how training is going.'
          : "We're still getting a clear read on your training. A few more "
                'runs from your plan will sharpen the picture.',
      limitations: const [],
      suggestion: null,
      progressLogged: showProgress ? logged : null,
      progressNeeded: showProgress ? minSessions : null,
      nextRun: inputs.nextRun,
      restToday: inputs.restToday,
    );
  }

  static List<String> _limitations(List<AssessedSession> s) {
    // "1 session was" / "2 sessions were".
    String n(int count) =>
        count == 1 ? '1 session was' : '$count sessions were';
    String h(int count) =>
        count == 1 ? '1 session has' : '$count sessions have';
    final out = <String>[];

    final unrated = s.where((x) => !x.isRated).length;
    if (unrated > 0) {
      out.add("${n(unrated)} not rated, so we couldn't judge effort there.");
    }
    final heat = s.where((x) => x.heatAffected).length;
    if (heat > 0) {
      out.add(
        "${n(heat)} in hot conditions — we don't count a slower pace or "
        'higher effort there against you.',
      );
    }
    final noWeather = s
        .where((x) => x.observation.heatSlowdownPercent == null)
        .length;
    if (noWeather > 0) {
      out.add(
        "${h(noWeather)} no weather data, so we couldn't check for heat.",
      );
    }
    final hillyNoGap = s
        .where((x) => x.paceUnavailable == PaceUnavailable.hillyWithoutGap)
        .length;
    if (hillyNoGap > 0) {
      out.add(
        '${n(hillyNoGap)} on a hilly route without grade-adjusted pace, so '
        "we didn't compare pace.",
      );
    }
    final noTarget = s
        .where((x) => x.paceUnavailable == PaceUnavailable.noTarget)
        .length;
    if (noTarget > 0) {
      out.add('${n(noTarget)} effort-based, with no pace target.');
    }
    final noPace = s
        .where((x) => x.paceUnavailable == PaceUnavailable.noPaceData)
        .length;
    if (noPace > 0) {
      out.add("${h(noPace)} no usable pace data.");
    }
    return out;
  }
}
