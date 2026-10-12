/// CoachingInsightCard — renders the read-only insight with its evidence;
/// the "plan not changed" note is contextual (pace-review recommendations
/// only); the "New" badge is reserved for genuinely new findings and is never
/// repeated for an unchanged insight.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/services/coaching_insights_loader.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/coaching_insights.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:run_app/widgets/coaching_insight_card.dart';

final _now = DateTime(2026, 10, 12, 20);

const _disclaimer = 'Suggestion only — your plan and paces have not changed.';
const _newBadge = Key('coaching-insight-new');

ResolvedWorkout _tempo() => ResolvedWorkout(
  templateId: 'tempo',
  name: 'Tempo Run',
  intent: WorkoutIntent.threshold,
  phase: TrainingPhase.build,
  blocks: [
    ResolvedBlock(
      type: BlockType.main,
      distanceKm: 6,
      paceMinSecondsPerKm: 295,
      paceMaxSecondsPerKm: 305,
    ),
  ],
);

/// Week-2 quality days (weekday 0–6 → 5–11 Oct), each linked to run id
/// `weekday + 1`.
MaterializedPlan _plan(List<int> weekdays) => MaterializedPlan(
  planId: 'p1',
  builtAt: DateTime(2026, 9, 28),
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
        for (final wd in weekdays)
          MaterializedDay(
            weekday: wd,
            slot: MaterializedSlot.quality1,
            intent: WorkoutIntent.threshold,
            templateId: 'tempo',
            workout: _tempo(),
            completion: DayCompletion(
              completedAt: DateTime(2026, 10, 5 + wd, 7),
              actualKm: 8,
              runId: '${wd + 1}',
            ),
          ),
      ],
    ),
  ],
);

/// 8 km tempo runs against a 5:00/km target: 4:45 (fast, RPE 4) by default.
RunLookup _runs({Map<int, (int, int)> overrides = const {}}) => (id) async {
  final (secs, rpe) = overrides[id] ?? (2280, 4);
  return RunRecord(
    id: id,
    distanceKm: 8,
    averagePace: '',
    durationSeconds: secs,
    date: DateTime(2026, 10, 4 + id, 7),
    routePolyline: '',
    rpe: rpe,
  );
};

class _Harness {
  String? seen;
  final written = <String>[];
  final reported = <InsightKind>[];
}

Widget _card(
  _Harness h,
  MaterializedPlan plan, {
  RunLookup? lookup,
  bool useMiles = false,
}) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: Scaffold(
    body: SingleChildScrollView(
      child: CoachingInsightCard(
        plan: plan,
        useMiles: useMiles,
        now: _now,
        loader: CoachingInsightsLoader(lookupRun: lookup ?? _runs()),
        readSeenFingerprint: () async => h.seen,
        writeSeenFingerprint: (fp) async {
          h.seen = fp;
          h.written.add(fp);
        },
        onNewInsightShown: h.reported.add,
      ),
    ),
  ),
);

Future<void> _pump(WidgetTester tester, Widget w) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(800, 2000);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(w);
  await tester.pumpAndSettle();
}

void main() {
  group('initial state (insufficient history)', () {
    testWidgets('empty-state copy, no New badge, no permanent disclaimer', (
      tester,
    ) async {
      final h = _Harness();
      await _pump(tester, _card(h, _plan(const [])));

      expect(find.text('Building your picture'), findsOneWidget);
      expect(
        find.textContaining(
          'Complete a tempo or interval workout from your plan and rate your '
          'effort afterward.',
        ),
        findsOneWidget,
      );
      expect(find.text('NEXT'), findsOneWidget);
      expect(
        find.text(
          'Complete and rate at least 2 tempo or interval sessions from your '
          'plan within 3 weeks to unlock your first coaching insight.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(_newBadge), findsNothing);
      expect(find.textContaining('have not changed'), findsNothing);
      expect(h.reported, isEmpty);
      expect(h.written, isEmpty);
    });

    testWidgets('one session is still the initial state, never New', (
      tester,
    ) async {
      final h = _Harness();
      await _pump(tester, _card(h, _plan(const [1])));
      expect(find.text('Building your picture'), findsOneWidget);
      expect(find.byKey(_newBadge), findsNothing);
      expect(h.reported, isEmpty);
    });

    testWidgets('the copy matches the rule: 2 rated sessions always unlock', (
      tester,
    ) async {
      // On-target pace, rated — no pattern, but no longer "insufficient".
      final h = _Harness();
      await _pump(
        tester,
        _card(
          h,
          _plan(const [1, 4]),
          lookup: _runs(overrides: {2: (2400, 6), 5: (2400, 6)}),
        ),
      );
      expect(find.text('Building your picture'), findsNothing);
    });
  });

  group('pace-review recommendation', () {
    testWidgets('marked New once, reported once (kind only), with a '
        'contextual "plan not changed" note', (tester) async {
      final h = _Harness();
      final plan = _plan(const [1, 4]);
      final before = jsonEncode(plan.toJson());
      await _pump(tester, _card(h, plan));

      expect(find.text('Ahead of your target paces'), findsOneWidget);
      expect(find.byKey(_newBadge), findsOneWidget);
      expect(find.text('RECOMMENDATION'), findsOneWidget);
      expect(find.textContaining('may be worth reviewing'), findsOneWidget);
      expect(find.text(_disclaimer), findsOneWidget);
      expect(
        find.textContaining('4:45/km vs 5:00/km target'),
        findsNWidgets(2),
      );
      expect(find.textContaining('15s faster'), findsNWidgets(2));

      expect(h.reported, [InsightKind.aheadOfTargets]);
      expect(h.written, hasLength(1));
      expect(jsonEncode(plan.toJson()), before, reason: 'plan untouched');
    });

    testWidgets('miles are honoured in the evidence lines', (tester) async {
      await _pump(
        tester,
        _card(_Harness(), _plan(const [1, 4]), useMiles: true),
      );
      expect(find.textContaining('/mi vs'), findsNWidgets(2));
    });
  });

  group('New badge lifecycle', () {
    testWidgets('unchanged insight on a fresh card is not New again', (
      tester,
    ) async {
      final h = _Harness();
      await _pump(tester, _card(h, _plan(const [1, 4])));
      expect(find.byKey(_newBadge), findsOneWidget);

      await tester.pumpWidget(const SizedBox()); // e.g. next app open
      await _pump(tester, _card(h, _plan(const [1, 4])));

      expect(find.byKey(_newBadge), findsNothing);
      expect(h.reported, hasLength(1));
      expect(h.written, hasLength(1));
    });

    testWidgets('unchanged insight after a refresh is not re-flagged', (
      tester,
    ) async {
      final h = _Harness();
      await _pump(tester, _card(h, _plan(const [1, 4])));
      expect(find.byKey(_newBadge), findsOneWidget);

      // Home reloads the plan (new instance, same evidence).
      await _pump(tester, _card(h, _plan(const [1, 4])));

      expect(find.text('Ahead of your target paces'), findsOneWidget);
      expect(find.byKey(_newBadge), findsNothing);
      expect(h.reported, hasLength(1));
    });

    testWidgets('a changed interpretation updates the card and is New; '
        'conflicting evidence gives no recommendation', (tester) async {
      final h = _Harness();
      await _pump(tester, _card(h, _plan(const [1, 4])));
      expect(find.text('Ahead of your target paces'), findsOneWidget);

      // A new completed run, slower than target at RPE 7 → conflicting.
      await _pump(
        tester,
        _card(
          h,
          _plan(const [1, 4, 6]),
          lookup: _runs(overrides: {7: (2560, 7)}),
        ),
      );

      expect(find.text('Mixed signals'), findsOneWidget);
      expect(find.byKey(_newBadge), findsOneWidget);
      expect(find.text('RECOMMENDATION'), findsNothing);
      expect(find.text(_disclaimer), findsNothing);
      expect(h.reported, [
        InsightKind.aheadOfTargets,
        InsightKind.mixedSignals,
      ]);
    });

    testWidgets('observational insights carry no disclaimer', (tester) async {
      final h = _Harness();
      await _pump(
        tester,
        _card(
          h,
          _plan(const [1, 4]),
          lookup: _runs(overrides: {2: (2400, 8), 5: (2400, 9)}),
        ),
      );
      expect(find.text('Quality sessions feeling hard'), findsOneWidget);
      expect(find.text('RECOMMENDATION'), findsNothing);
      expect(find.text(_disclaimer), findsNothing);
    });
  });
}
