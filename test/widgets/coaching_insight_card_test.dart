/// CoachingInsightCard — renders the read-only insight, with its evidence
/// behind "See why"; the "plan not changed" note is contextual (pace-review
/// recommendations only); the "New" badge is reserved for genuinely new
/// findings and is never repeated for an unchanged insight.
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

const _disclaimer = kCoachingInsightUnchangedNote;
const _newBadge = Key('coaching-insight-new');
const _toggle = Key('coaching-insight-details-toggle');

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

      expect(find.text('Getting to know your running'), findsOneWidget);
      expect(find.textContaining("We're getting to know"), findsOneWidget);
      expect(find.text('0 of 2 runs logged'), findsOneWidget);
      // The old card repeated its instruction in a NEXT line.
      expect(find.text('NEXT'), findsNothing);
      expect(
        find.byKey(const Key('coaching-insight-suggestion')),
        findsNothing,
      );
      expect(find.byKey(_toggle), findsNothing);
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
      expect(find.text('Getting to know your running'), findsOneWidget);
      expect(find.text('1 of 2 runs logged'), findsOneWidget);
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
      expect(find.text('Getting to know your running'), findsNothing);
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
      expect(find.textContaining('may be ready for a review'), findsOneWidget);
      expect(find.text(_disclaimer), findsOneWidget);

      // Evidence stays behind "See why".
      expect(find.textContaining('vs 5:00/km target'), findsNothing);
      await tester.tap(find.byKey(_toggle));
      await tester.pumpAndSettle();
      expect(find.text('Hide details'), findsOneWidget);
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
      await tester.tap(find.byKey(_toggle));
      await tester.pumpAndSettle();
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
        'conflicting pace evidence gives no recommendation', (tester) async {
      final h = _Harness();
      await _pump(tester, _card(h, _plan(const [1, 4])));
      expect(find.text('Ahead of your target paces'), findsOneWidget);

      // A new completed run, slower than target at RPE 7 → conflicting pace,
      // so 3 of 3 planned runs done (consistency) is the finding.
      await _pump(
        tester,
        _card(
          h,
          _plan(const [1, 4, 6]),
          lookup: _runs(overrides: {7: (2560, 7)}),
        ),
      );

      expect(find.text('Showing up consistently'), findsOneWidget);
      expect(find.byKey(_newBadge), findsOneWidget);
      expect(find.text(_disclaimer), findsNothing);
      expect(h.reported, [InsightKind.aheadOfTargets, InsightKind.consistent]);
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
      expect(find.text('Quality sessions feeling tough'), findsOneWidget);
      expect(find.text(_disclaimer), findsNothing);
    });
  });

  group('easy runs and the next run', () {
    ResolvedWorkout easy() => ResolvedWorkout(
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

    MaterializedDay easyDay(int wd, {bool done = true}) => MaterializedDay(
      weekday: wd,
      slot: MaterializedSlot.easy,
      intent: WorkoutIntent.aerobicBase,
      templateId: 'easy',
      workout: easy(),
      completion: done
          ? DayCompletion(
              completedAt: DateTime(2026, 10, 5 + wd, 7),
              actualKm: 8,
              runId: '${wd + 1}',
            )
          : null,
    );

    MaterializedPlan plan(
      List<MaterializedDay> week2, [
      List<MaterializedDay> week3 = const [],
    ]) => MaterializedPlan(
      planId: 'p1',
      builtAt: DateTime(2026, 9, 28),
      builtFromVdot: 45,
      inputsFingerprint: 'fp',
      weeks: [
        for (final (n, days) in [(2, week2), (3, week3)])
          MaterializedWeek(
            weekNumber: n,
            phase: TrainingPhase.build,
            targetKm: 40,
            isCutback: false,
            isFrozen: false,
            days: days,
          ),
      ],
    );

    testWidgets('easy runs too fast, with the range behind See why', (
      tester,
    ) async {
      final h = _Harness();
      // 8 km in 2640 s = 5:30/km against a 6:00–6:30/km range.
      await _pump(
        tester,
        _card(
          h,
          plan([easyDay(1), easyDay(3)]),
          lookup: _runs(overrides: {2: (2640, 3), 4: (2640, 3)}),
        ),
      );
      expect(find.text('Your easy runs are a bit quick'), findsOneWidget);
      expect(find.byKey(_newBadge), findsOneWidget);
      expect(h.reported, [InsightKind.easyTooFast]);

      await tester.tap(find.byKey(_toggle));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('5:30/km vs 6:00–6:30/km range'),
        findsNWidgets(2),
      );
      expect(find.textContaining('30s faster'), findsNWidgets(2));
    });

    testWidgets('building state shows the next open run', (tester) async {
      // Week 3 Tuesday = 13 Oct; "now" is Monday 12 Oct.
      await _pump(
        tester,
        _card(_Harness(), plan(const [], [easyDay(1, done: false)])),
      );
      expect(find.text('Getting to know your running'), findsOneWidget);
      expect(find.text('Next up · Tomorrow · Easy Run'), findsOneWidget);
    });

    testWidgets('Next up skips rest days and uses the planned workout', (
      tester,
    ) async {
      // Tue 13 Oct is a rest day; the next real run is Thu 15 Oct's tempo.
      final rest = MaterializedDay(weekday: 1, slot: MaterializedSlot.rest);
      final tempo = MaterializedDay(
        weekday: 3,
        slot: MaterializedSlot.quality1,
        intent: WorkoutIntent.threshold,
        templateId: 'tempo',
        workout: _tempo(),
      );
      await _pump(tester, _card(_Harness(), plan(const [], [rest, tempo])));
      expect(find.text('Next up · Thu 15 Oct · Tempo Run'), findsOneWidget);
      expect(find.textContaining('Tomorrow'), findsNothing);
      expect(find.textContaining('Rest day'), findsNothing);
    });

    testWidgets('a rest day today is shown alongside the next run', (
      tester,
    ) async {
      // Mon 12 Oct ("now") is a rest day; next runs Tue 13 / Thu 15 Oct.
      final rest = MaterializedDay(weekday: 0, slot: MaterializedSlot.rest);
      final tempo = MaterializedDay(
        weekday: 3,
        slot: MaterializedSlot.quality1,
        intent: WorkoutIntent.threshold,
        templateId: 'tempo',
        workout: _tempo(),
      );
      await _pump(tester, _card(_Harness(), plan(const [], [rest, tempo])));
      expect(
        find.text('Rest day today · Next run Thu 15 Oct · Tempo Run'),
        findsOneWidget,
      );

      await _pump(
        tester,
        _card(_Harness(), plan(const [], [rest, easyDay(1, done: false)])),
      );
      expect(
        find.text('Rest day today · Next run tomorrow · Easy Run'),
        findsOneWidget,
      );
    });
  });
}
