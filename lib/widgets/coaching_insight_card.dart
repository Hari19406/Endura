/// CoachingInsightCard — Home "COACH INSIGHT" card (Coaching Insights V1).
///
/// READ-ONLY: interprets the athlete's recent plan quality sessions via
/// [CoachingInsights] and explains what it sees, the evidence, the limitations
/// and (when justified) a next step. It never changes the plan, paces or
/// vDOT. Only a pace-review recommendation — the one thing that could be
/// mistaken for an applied change — carries a "plan not changed" note.
///
/// The only thing it stores is the fingerprint of the last insight shown (a
/// UI convenience in SharedPreferences, not coaching state), so an unchanged
/// insight is not presented — or reported to analytics — as a new discovery.
/// The "New" badge is reserved for real findings: never the initial
/// "Building your picture" state or a "no clear trend" result.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engines/plan/materialized_plan.dart';
import '../services/analytics_service.dart';
import '../services/coaching_insights_loader.dart';
import '../theme/app_colors.dart';
import '../utils/coaching_insights.dart';
import '../utils/unit_utils.dart';

const String kCoachingInsightSeenPref = 'coaching_insight_seen_fingerprint';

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
      final observations = await loader.load(widget.plan, now: now);
      insight = CoachingInsights.evaluate(observations, now: now);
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

    return Container(
      key: const Key('coaching-insight-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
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
            style: TextStyle(
              fontSize: 13.5,
              height: 1.35,
              color: c.textPrimary,
            ),
          ),
          if (insight.sessions.isNotEmpty) ...[
            const SizedBox(height: 10),
            _label(context, 'EVIDENCE'),
            const SizedBox(height: 4),
            for (final s in insight.sessions) _sessionLine(context, s),
          ],
          if (insight.limitations.isNotEmpty) ...[
            const SizedBox(height: 8),
            _label(context, 'LIMITATIONS'),
            const SizedBox(height: 4),
            for (final l in insight.limitations)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '• $l',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: c.textSecondary,
                  ),
                ),
              ),
          ],
          if (insight.suggestion != null) ...[
            const SizedBox(height: 10),
            _label(
              context,
              insight.suggestsPaceReview ? 'RECOMMENDATION' : 'NEXT',
            ),
            const SizedBox(height: 4),
            Text(
              insight.suggestion!,
              key: const Key('coaching-insight-suggestion'),
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: c.textPrimary,
              ),
            ),
            // Contextual: only a pace-review recommendation could be read as
            // an applied change.
            if (insight.suggestsPaceReview) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 13,
                    color: c.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Suggestion only — your plan and paces have not changed.',
                      key: const Key('coaching-insight-unchanged'),
                      style: TextStyle(fontSize: 11.5, color: c.textTertiary),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Text(
    text,
    style: TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.8,
      color: context.colors.textTertiary,
    ),
  );

  Widget _sessionLine(BuildContext context, AssessedSession s) {
    final c = context.colors;
    final o = s.observation;
    final parts = <String>[];

    final target = o.targetPaceSecPerKm;
    final compared = s.comparedPaceSecPerKm;
    if (compared != null && target != null) {
      parts.add(
        '${_pace(compared)}${s.usedGap ? ' (GAP)' : ''} vs ${_pace(target.toDouble())} target',
      );
      final delta = s.deltaSecPerKm!;
      final shown = UnitUtils.displayPaceSeconds(
        delta.abs(),
        widget.useMiles,
      ).round();
      parts.add(
        s.signal == PaceSignal.onTarget
            ? 'on target'
            : '${shown}s ${delta < 0 ? 'faster' : 'slower'}',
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

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${DateFormat('EEE d MMM').format(o.date)} · ${o.workoutName}',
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

  String _pace(double secPerKm) =>
      '${UnitUtils.formatSeconds(UnitUtils.displayPaceSeconds(secPerKm, widget.useMiles).round())}'
      '${UnitUtils.perUnitLabel(widget.useMiles)}';

  static String _title(InsightKind k) => switch (k) {
    InsightKind.insufficientData => 'Building your picture',
    InsightKind.mixedSignals => 'Mixed signals',
    InsightKind.harderThanPrescribed => 'Quality sessions feeling hard',
    InsightKind.aheadOfTargets => 'Ahead of your target paces',
    InsightKind.behindTargets => 'Running behind target paces',
    InsightKind.onTarget => 'Hitting your targets',
    InsightKind.noClearTrend => 'Steady — no clear trend',
  };
}
