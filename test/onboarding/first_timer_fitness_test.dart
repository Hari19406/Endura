/// First-timers ("Train for your first …") are asked how long they can run
/// nonstop instead of a race time they don't have. Each answer maps to a
/// conservative, provisional VDOT; the reveal's Goal row is read-only for
/// them; and the welcome summary leads with finishing, not a projected time.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:run_app/onboarding/plan_reveal_data.dart';
import 'package:run_app/onboarding/plan_reveal_page.dart';
import 'package:run_app/onboarding/run_capability.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

OnboardingAnswers _answers({
  bool isFirstTimer = true,
  String? runCapability = '10_20',
  int currentTimeSec = 0,
}) => OnboardingAnswers(
  goal: 'half_marathon',
  raceDate: DateTime(2026, 4, 6),
  experienceRaw: 'just_starting',
  experienceBridged: 'beginner',
  raceGoalRaw: 'finish',
  baselineWeeklyKm: 15,
  runsPerWeek: 3,
  selectedDays: const [1, 3, 5],
  longRunDayIndex: 5,
  paceDistance: '10k',
  paceDistanceKm: 10,
  currentTimeSec: currentTimeSec,
  startDate: DateTime(2026, 1, 5),
  planWeeks: 12,
  vdot: 30,
  vdotProvisional: currentTimeSec == 0,
  isFirstTimer: isFirstTimer,
  runCapability: runCapability,
);

void main() {
  group('RunCapability', () {
    test('answers map to conservative starting VDOTs at the engine floor+', () {
      expect(RunCapability.values.map((c) => c.vdot).toList(), [
        30,
        30,
        32,
        34,
      ]);
    });

    test('keys round-trip (they are persisted)', () {
      for (final c in RunCapability.values) {
        expect(RunCapability.fromKey(c.key), c);
      }
      expect(RunCapability.fromKey(null), isNull);
      expect(RunCapability.fromKey('bogus'), isNull);
    });

    test('a time is only offered for distances shorter than the goal', () {
      expect(firstTimerTimeDistances('5k'), ['5k']);
      expect(firstTimerTimeDistances('10k'), ['5k']);
      expect(firstTimerTimeDistances('half_marathon'), ['5k', '10k']);
      expect(firstTimerTimeDistances('marathon'), ['5k', '10k', 'half']);
    });
  });

  testWidgets('a first 5K asks how long you can run, and each answer sets a '
      'provisional VDOT', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);

    ({int vdot, bool provisional}) vdot() =>
        (tester.state(find.byType(OnboardingScreen)) as dynamic).debugVdot
            as ({int vdot, bool provisional});

    await tester.tap(find.text('Train for your first 5K'));
    await _settle(tester);
    await tester.tap(find.text('10–20 km/week'));
    await tester.pump();
    // weekly volume → runs → days → long-run day → fitness
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Continue'));
      await _settle(tester);
    }

    expect(find.text('How long can you run\nwithout stopping?'), findsOneWidget);
    expect(find.text("What's your\ncurrent race time?"), findsNothing);
    expect(find.text('I have a recent 5K time'), findsOneWidget);

    // Nothing picked yet: Continue does nothing.
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('How long can you run\nwithout stopping?'), findsOneWidget);

    for (final c in RunCapability.values) {
      await tester.tap(find.text(c.label));
      await tester.pump();
      expect(vdot().vdot, c.vdot, reason: c.key);
      expect(vdot().provisional, isTrue, reason: c.key);
    }

    // The time link swaps in the wheel; backing out restores the answer.
    await tester.tap(find.text('I have a recent 5K time'));
    await _settle(tester);
    expect(find.text('Your recent\nshorter-race time'), findsOneWidget);
    expect(find.text('10K'), findsNothing);
    await tester.tap(find.text("I don't have a time"));
    await _settle(tester);
    expect(vdot().vdot, RunCapability.fortyPlus.vdot);
    expect(vdot().provisional, isTrue);

    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('When do you want\nto start?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('reveal receipt', () {
    test('a first-timer goal row reads "finish" and is not editable', () {
      final rows = buildReceiptRows(_answers(), null, useMiles: false);
      final goal = rows.firstWhere((r) => r.label == 'Goal');
      expect(goal.value, 'Finish my first half');
      expect(goal.editTarget, isNull);
    });

    test('a racer goal row stays editable', () {
      final rows = buildReceiptRows(
        _answers(isFirstTimer: false, runCapability: null),
        null,
        useMiles: false,
      );
      final goal = rows.firstWhere((r) => r.label == 'Goal');
      expect(goal.editTarget, PlanEditTarget.goal);
    });

    test('fitness row shows the run-time answer, or the real time', () {
      expect(fitnessLabel(_answers()), 'Runs 10–20 min nonstop');
      expect(
        fitnessLabel(_answers(runCapability: null, currentTimeSec: 3300)),
        startsWith('vDOT 30 · '),
      );
    });
  });

  group('welcome summary', () {
    Widget welcome({required bool isFirstTimer}) => MaterialApp(
      home: Scaffold(
        body: OPageWelcome(
          firstName: 'Runner',
          goal: '5k',
          vdot: 30,
          planWeeks: 12,
          experienceLevel: 'beginner',
          currentTimeSec: 1800,
          timeIsEstimate: true,
          paceDistanceKm: 5,
          runsPerWeek: 3,
          baselineWeeklyKm: 10,
          raceDate: null,
          isFirstTimer: isFirstTimer,
          fitnessSummary: isFirstTimer ? 'Runs 10–20 min nonstop' : null,
          onContinue: () {},
        ),
      ),
    );

    testWidgets('a first-timer sees the finish goal, not projections', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(welcome(isFirstTimer: true));

      expect(find.text('Finish your\nfirst 5K'), findsOneWidget);
      expect(
        find.text('Starting point · Runs 10–20 min nonstop'),
        findsOneWidget,
      );
      expect(find.text('PROJECTED FINISH'), findsNothing);
      expect(find.text('ALSO WITHIN REACH'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a racer still sees the projection', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(welcome(isFirstTimer: false));

      expect(find.text('PROJECTED FINISH'), findsOneWidget);
      expect(find.text('ALSO WITHIN REACH'), findsOneWidget);
    });
  });
}
