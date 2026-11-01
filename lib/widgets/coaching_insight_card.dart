/// CoachingInsightCard — Home "COACH INSIGHT" card.
///
/// READ-ONLY: shows the single most useful finding from the athlete's recent
/// plan runs ([CoachingInsights.evaluateAll]) as a headline, one sentence and
/// (when justified) a next step. The evidence and its limitations sit behind
/// a "See why" toggle. While there's no finding yet, it shows progress
/// towards the first one and the next planned run. It never changes the plan,
/// paces or vDOT. Only a pace-review recommendation — the one thing that
/// could be mistaken for an applied change — carries a "plan not changed"
/// note.
///
/// The only thing it stores is the fingerprint of the last insight shown (a
/// UI convenience in SharedPreferences, not coaching state), so an unchanged
/// insight is not presented — or reported to analytics — as a new discovery.
/// The "New" badge is reserved for real findings: never the initial
/// "getting to know you" state or a "no clear trend" result.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engines/plan/materialized_plan.dart';
import '../services/analytics_service.dart';
import '../services/coaching_insights_loader.dart';
import '../theme/app_colors.dart';
import '../utils/coaching_insights.dart';
import '../utils/unit_utils.dart';
import 'glass_card.dart';

const String kCoachingInsightSeenPref = 'coaching_insight_seen_fingerprint';

/// Shown under a pace-review recommendation only.
const String kCoachingInsightUnchangedNote =
    "Just a heads-up — we haven't changed your plan or paces.";

class CoachingInsightCard extends StatefulWidget {
  /// The plan the screen already loaded. Never re-loaded or written here.
  final MaterializedPlan plan;
  final bool useMiles;

  /// Overridable for tests.
  final DateTime? now;
  final CoachingInsightsLoader? loader;
  final Future<String?> Function()? readSeenFingerprint;
  final Future<void> Function(String fingerprint)? writeSeenFingerprint;

  /// Called once per new insight with its kind only. Defaults to the
  /// `coaching_insight_shown` analytics event.
  final void Function(InsightKind kind)? onNewInsightShown;

  const CoachingInsightCard({
    super.key,
    required this.plan,
    required this.useMiles,
    this.now,
    this.loader,
    this.readSeenFingerprint,
    this.writeSeenFingerprint,
    this.onNewInsightShown,
  });

  @override
  State<CoachingInsightCard> createState() => _CoachingInsightCardState();
}

class _CoachingInsightCardState extends State<CoachingInsightCard> {
  CoachingInsight? _insight;
  bool _isNew = false;
  bool _expanded = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _evaluate();
  }

  @override
  void didUpdateWidget(CoachingInsightCard old) {
    super.didUpdateWidget(old);
    // Home reloads the plan after a completed run — re-evaluate then.
    if (!identical(old.plan, widget.plan)) _evaluate();
  }

  Future<void> _evaluate() async {
    final generation = ++_generation;
    final now = widget.now ?? DateTime.now();
    CoachingInsight? insight;
    try {
      final loader = widget.loader ?? CoachingInsightsLoader();
      final inputs = await loader.loadInputs(widget.plan, now: now);
      insight = CoachingInsights.evaluateAll(inputs, now: now);
    } catch (e) {
      debugPrint('[CoachingInsightCard] evaluation failed: $e');
      insight = null;
    }
    if (!mounted || generation != _generation) return;

    var isNew = false;
    if (insight != null && _isDiscovery(insight.kind)) {
      final fp = insight.fingerprint;
      final previous = _insight?.fingerprint;
      if (previous == fp) {
        // Same insight re-evaluated (e.g. Home refresh after a run) — it was
        // already presented as new once; don't flag it again.
        isNew = false;
      } else {
        try {
          final seen = await (widget.readSeenFingerprint ?? _readSeen)();
          isNew = seen != fp;
          if (isNew) {
            await (widget.writeSeenFingerprint ?? _writeSeen)(fp);
            (widget.onNewInsightShown ?? _reportShown)(insight.kind);
          }
        } catch (e) {
          debugPrint('[CoachingInsightCard] seen-state failed: $e');
        }
      }
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _insight = insight;
      _isNew = isNew;
    });
  }

  /// Kinds that are a finding worth flagging as new. The initial state and
  /// "no clear trend" are not discoveries.
  static bool _isDiscovery(InsightKind kind) =>
      kind != InsightKind.insufficientData && kind != InsightKind.noClearTrend;

  static Future<String?> _readSeen() async =>
      (await SharedPreferences.getInstance()).getString(
        kCoachingInsightSeenPref,
      );

  static Future<void> _writeSeen(String fp) async =>
      (await SharedPreferences.getInstance()).setString(
        kCoachingInsightSeenPref,
        fp,
      );

  static void _reportShown(InsightKind kind) {
    // Kind only — no RPE, HR, pace or other run data.
    Analytics.capture(
      'coaching_insight_shown',
      properties: {'kind': kind.name},
    );
  }

  @override
  Widget build(BuildContext context) {
    final insight = _insight;
    if (insight == null) return const SizedBox.shrink();
    final c = context.colors;
    final hasDetails =
        insight.sessions.isNotEmpty || insight.easyRuns.isNotEmpty;
    final logged = insight.progressLogged;
    final needed = insight.progressNeeded;
    final nextRun = insight.nextRun;

    return Container(
      key: const Key('coaching-insight-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: glassCardDecoration(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _title(insight.kind),
                  key: const Key('coaching-insight-title'),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
              if (_isNew)
                Container(
                  key: const Key('coaching-insight-new'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'New',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            insight.interpretation,
            key: const Key('coaching-insight-interpretation'),
            style: TextStyle(fontSize: 14, height: 1.4, color: c.textPrimary),
          ),
          if (insight.suggestion != null) ...[
            const SizedBox(height: 6),
            Text(
              insight.suggestion!,
              key: const Key('coaching-insight-suggestion'),
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: c.textSecondary,
              ),
            ),
          ],
          // Contextual: only a pace-review recommendation could be read as
          // an applied change.
          if (insight.suggestsPaceReview) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  PhosphorIconsRegular.info,
                  size: 13,
                  color: c.textTertiary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    kCoachingInsightUnchangedNote,
                    key: const Key('coaching-insight-unchanged'),
                    style: TextStyle(fontSize: 11.5, color: c.textTertiary),
                  ),
                ),
              ],
            ),
          ],
          if (logged != null && needed != null) ...[
            const SizedBox(height: 12),
            _progress(context, logged, needed),
          ],
          if (nextRun != null || insight.restToday) ...[
            const SizedBox(height: 10),
            _nextRunLine(context, nextRun, restToday: insight.restToday),
          ],
          if (hasDetails) ...[
            const SizedBox(height: 6),
            _detailsToggle(context),
            if (_expanded) _details(context, insight),
          ],
        ],
      ),
    );
  }

  Widget _progress(BuildContext context, int logged, int needed) {
    final c = context.colors;
    return Row(
      key: const Key('coaching-insight-progress'),
      children: [
        for (var i = 0; i < needed; i++)
          Container(
            width: 22,
            height: 4,
            margin: const EdgeInsets.only(right: 4),
            decoration: BoxDecoration(
              color: i < logged ? c.accent : c.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        const SizedBox(width: 6),
        Text(
          '$logged of $needed runs logged',
          style: TextStyle(fontSize: 12, color: c.textSecondary),
        ),
      ],
    );
  }

  /// "Next up · Today · Easy Run", or on a rest day
  /// "Rest day today · Next run tomorrow · Easy Run".
  Widget _nextRunLine(
    BuildContext context,
    UpcomingRun? run, {
    required bool restToday,
  }) {
    final c = context.colors;
    String? when;
    if (run != null) {
      final now = widget.now ?? DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final days = DateTime(
        run.date.year,
        run.date.month,
        run.date.day,
      ).difference(today).inDays;
      when = switch (days) {
        0 => 'Today',
        1 => restToday ? 'tomorrow' : 'Tomorrow',
        _ => DateFormat('EEE d MMM').format(run.date),
      };
    }
    final text = restToday
        ? [
            'Rest day today',
            if (run != null) 'Next run $when · ${run.workoutName}',
          ].join(' · ')
        : 'Next up · $when · ${run!.workoutName}';
    return Text(
      text,
      key: const Key('coaching-insight-next-run'),
      style: TextStyle(fontSize: 12.5, color: c.textSecondary),
    );
  }

  Widget _detailsToggle(BuildContext context) {
    final c = context.colors;
    return InkWell(
      key: const Key('coaching-insight-details-toggle'),
      onTap: () => setState(() => _expanded = !_expanded),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _expanded ? 'Hide details' : 'See why',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              _expanded
                  ? PhosphorIconsRegular.caretUp
                  : PhosphorIconsRegular.caretDown,
              size: 13,
              color: c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _details(BuildContext context, CoachingInsight insight) {
    final c = context.colors;
    return Padding(
      key: const Key('coaching-insight-details'),
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in insight.sessions) _sessionLine(context, s),
          for (final r in insight.easyRuns) _easyLine(context, r),
          for (final l in insight.limitations)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                l,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.3,
                  color: c.textTertiary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sessionLine(BuildContext context, AssessedSession s) {
    final o = s.observation;
    final parts = <String>[];

    final target = o.targetPaceSecPerKm;
    final compared = s.comparedPaceSecPerKm;
    if (compared != null && target != null) {
      parts.add(
        '${_pace(compared)}${s.usedGap ? ' (GAP)' : ''} vs ${_pace(target.toDouble())} target',
      );
      final delta = s.deltaSecPerKm!;
      parts.add(
        s.signal == PaceSignal.onTarget
            ? 'on target'
            : '${_seconds(delta)}s ${delta < 0 ? 'faster' : 'slower'}',
      );
    } else {
      parts.add(switch (s.paceUnavailable) {
        PaceUnavailable.noTarget => 'effort-based session',
        PaceUnavailable.hillyWithoutGap => 'hilly — pace not compared',
        _ => 'no usable pace',
      });
    }
    parts.add(o.rpe != null ? 'RPE ${o.rpe}' : 'not rated');
    if (o.avgHeartRate != null) parts.add('${o.avgHeartRate} bpm');
    if (o.tempC != null) {
      parts.add('${o.tempC!.round()}°C${s.heatAffected ? ' (hot)' : ''}');
    }
    return _evidenceLine(context, o.date, o.workoutName, parts);
  }

  Widget _easyLine(BuildContext context, AssessedEasyRun r) {
    final o = r.observation;
    final parts = <String>[];
    final compared = r.comparedPaceSecPerKm;
    if (compared != null) {
      final fastEnd = UnitUtils.formatSeconds(
        UnitUtils.displayPaceSeconds(
          o.targetPaceMinSecPerKm.toDouble(),
          widget.useMiles,
        ).round(),
      );
      parts.add(
        '${_pace(compared)}${r.usedGap ? ' (GAP)' : ''} vs '
        '$fastEnd–${_pace(o.targetPaceMaxSecPerKm.toDouble())} range',
      );
      parts.add(switch (r.signal) {
        EasyPaceSignal.tooFast => '${_seconds(r.deltaSecPerKm!)}s faster',
        EasyPaceSignal.slower => 'easier than range',
        _ => 'in range',
      });
    } else {
      parts.add(r.hilly ? 'hilly — pace not compared' : 'no usable pace');
    }
    if (o.rpe != null) parts.add('RPE ${o.rpe}');
    return _evidenceLine(context, o.date, o.workoutName, parts);
  }

  Widget _evidenceLine(
    BuildContext context,
    DateTime date,
    String name,
    List<String> parts,
  ) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${DateFormat('EEE d MMM').format(date)} · $name',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
          ),
          Text(
            parts.join(' · '),
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
        ],
      ),
    );
  }

  /// A pace difference in the athlete's unit, whole seconds.
  int _seconds(double deltaSecPerKm) => UnitUtils.displayPaceSeconds(
    deltaSecPerKm.abs(),
    widget.useMiles,
  ).round();

  String _pace(double secPerKm) =>
      '${UnitUtils.formatSeconds(UnitUtils.displayPaceSeconds(secPerKm, widget.useMiles).round())}'
      '${UnitUtils.perUnitLabel(widget.useMiles)}';

  static String _title(InsightKind k) => switch (k) {
    InsightKind.insufficientData => 'Getting to know your running',
    InsightKind.mixedSignals => 'Mixed signals',
    InsightKind.harderThanPrescribed => 'Quality sessions feeling tough',
    InsightKind.aheadOfTargets => 'Ahead of your target paces',
    InsightKind.behindTargets => 'A little behind target pace',
    InsightKind.onTarget => 'Right on target',
    InsightKind.noClearTrend => 'Steady going',
    InsightKind.easyTooFast => 'Your easy runs are a bit quick',
    InsightKind.easyOnTarget => 'Easy runs staying easy',
    InsightKind.consistent => 'Showing up consistently',
  };
}
