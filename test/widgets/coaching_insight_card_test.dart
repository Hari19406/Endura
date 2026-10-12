/// CoachingInsightCard — renders the read-only insight with its evidence,
/// always states the plan is unchanged, and does not present an unchanged
/// insight as new (or report it twice).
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

MaterializedDay _q(int weekday, String runId) => MaterializedDay(
  weekday: weekday,
  slot: MaterializedSlot.quality1,
  intent: WorkoutIntent.threshold,
  templateId: 'tempo',
  workout: _tempo(),
  completion: DayCompletion(
    completedAt: DateTime(2026, 10, 5 + weekday, 7),
    actualKm: 8,
    runId: runId,
  ),
);

MaterializedPlan _plan() => MaterializedPlan(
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
      days: [_q(1, '1'), _q(4, '2')],
    ),
  ],
);

/// Two tempo runs at 4:45/km (15 s/km under a 5:00 target), rated 4.
RunRecord _run(int id) => RunRecord(
  id: id,
  distanceKm: 8,
  averagePace: '4:45',
  durationSeconds: 2280,
  date: DateTime(2026, 10, id == 1 ? 6 : 9, 7),
  routePolyline: '',
  rpe: 4,
);

Future<void> _pump(
  WidgetTester tester, {
  required MaterializedPlan plan,
  required String? seen,
  required List<String> written,
  required List<InsightKind> reported,
  bool useMiles = false,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(800, 2000);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: const [AppColors.dark]),
      home: Scaffold(
        body: SingleChildScrollView(
          child: CoachingInsightCard(
            plan: plan,
            useMiles: useMiles,
            now: _now,
            loader: CoachingInsightsLoader(lookupRun: (id) async => _run(id)),
            readSeenFingerprint: () async => seen,
            writeSeenFingerprint: (fp) async => written.add(fp),
            onNewInsightShown: reported.add,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows insight, evidence, recommendation and unchanged-plan '
      'footer; first sighting is New and reported once (kind only)', (
    tester,
  ) async {
    final written = <String>[];
    final reported = <InsightKind>[];
    final plan = _plan();
    final before = jsonEncode(plan.toJson());

    await _pump(
      tester,
      plan: plan,
      seen: null,
      written: written,
      reported: reported,
    );

    expect(find.text('Ahead of your target paces'), findsOneWidget);
    expect(find.byKey(const Key('coaching-insight-new')), findsOneWidget);
    expect(find.text('RECOMMENDATION'), findsOneWidget);
    expect(find.textContaining('may be worth reviewing'), findsOneWidget);
    expect(
      find.text('Your training plan and paces have not changed.'),
      findsOneWidget,
    );
    expect(find.textContaining('4:45/km vs 5:00/km target'), findsNWidgets(2));
    expect(find.textContaining('15s faster'), findsNWidgets(2));

    expect(reported, [InsightKind.aheadOfTargets]);
    expect(written, hasLength(1));
    expect(jsonEncode(plan.toJson()), before, reason: 'plan untouched');
  });

  testWidgets('an unchanged insight is not presented as new', (tester) async {
    final first = <String>[];
    await _pump(
      tester,
      plan: _plan(),
      seen: null,
      written: first,
      reported: [],
    );

    // A fresh card (e.g. next app open) — not the same widget state.
    await tester.pumpWidget(const SizedBox());

    final written = <String>[];
    final reported = <InsightKind>[];
    await _pump(
      tester,
      plan: _plan(),
      seen: first.single,
      written: written,
      reported: reported,
    );

    expect(find.byKey(const Key('coaching-insight-new')), findsNothing);
    expect(reported, isEmpty);
    expect(written, isEmpty);
  });

  testWidgets('miles are honoured in the evidence lines', (tester) async {
    await _pump(
      tester,
      plan: _plan(),
      seen: null,
      written: [],
      reported: [],
      useMiles: true,
    );
    expect(find.textContaining('/mi vs'), findsNWidgets(2));
  });

  testWidgets('no evidence → honest "building" state, still read-only', (
    tester,
  ) async {
    final empty = MaterializedPlan(
      planId: 'p1',
      builtAt: DateTime(2026, 9, 28),
      builtFromVdot: 45,
      inputsFingerprint: 'fp',
      weeks: const [],
    );
    await _pump(tester, plan: empty, seen: null, written: [], reported: []);
    expect(find.text('Building your picture'), findsOneWidget);
    expect(
      find.text('Your training plan and paces have not changed.'),
      findsOneWidget,
    );
  });
}
