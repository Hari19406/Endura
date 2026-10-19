/// Onboarding funnels for the Run faster and Intro to running goals.
///
/// Run faster: no race questions, and the current-time page is mandatory —
/// Continue stays disabled until the athlete moves a wheel (the placeholder
/// time is not an answer). Intro: an absolute-beginner walk/run path that only
/// asks for training days and a plan length.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/engines/plan/run_faster_targets.dart';
import 'package:run_app/engines/plan/walk_run_program.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:run_app/onboarding/open_goals.dart';
import 'package:run_app/onboarding/plan_reveal_data.dart';
import 'package:run_app/onboarding/plan_reveal_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

({int vdot, bool provisional}) _vdot(WidgetTester tester) =>
    (tester.state(find.byType(OnboardingScreen)) as dynamic).debugVdot
        as ({int vdot, bool provisional});

/// The wizard's bottom Continue button.
bool _continueEnabled(WidgetTester tester) {
  final button = tester.widget<ElevatedButton>(
    find.ancestor(
      of: find.text('Continue'),
      matching: find.byType(ElevatedButton),
    ),
  );
  return button.onPressed != null;
}

final _now = DateTime(2026, 10, 19); // a Monday

OnboardingAnswers _introAnswers({int weeks = 10}) => OnboardingAnswers(
  goal: kIntroGoalKey,
  raceDate: _now.add(Duration(days: weeks * 7)),
  experienceRaw: 'just_starting',
  experienceBridged: 'beginner',
  baselineWeeklyKm: 0,
  runsPerWeek: 3,
  selectedDays: const [0, 2, 4],
  longRunDayIndex: 5,
  paceDistance: '5k',
  paceDistanceKm: 5,
  currentTimeSec: 0,
  startDate: _now,
  planWeeks: weeks,
  vdot: 30,
  vdotProvisional: true,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('goal page', () {
    Widget host({
      VoidCallback? onRunFaster,
      VoidCallback? onIntro,
      String? selected,
    }) => MaterialApp(
      home: Scaffold(
        body: OPageGoal(
          selected: selected,
          onOpenRaceFunnel: () {},
          onSelectFirstTimer: (_) {},
          onSelectGeneralFitness: () {},
          onSelectRunFaster: onRunFaster,
          onSelectIntro: onIntro,
        ),
      ),
    );

    testWidgets(
      '"Run faster" and "Intro to running" are selectable when wired',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 2000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var fast = 0, intro = 0;
        await tester.pumpWidget(
          host(onRunFaster: () => fast++, onIntro: () => intro++),
        );

        await tester.tap(find.text('Run faster'));
        await tester.pump();
        await tester.tap(find.text('Intro to running'));
        await tester.pump();

        expect(fast, 1);
        expect(intro, 1);
        expect(find.textContaining('coming soon'), findsNothing);
        // The two rows left out of this pass stay "Coming soon".
        expect(find.text('Get back into running'), findsOneWidget);
        expect(find.text('Return from injury'), findsOneWidget);
        expect(find.text('Coming soon'), findsNWidgets(2));
      },
    );

    testWidgets('each new row shows selected for its own goal key', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final key in [kRunFasterGoalKey, kIntroGoalKey]) {
        await tester.pumpWidget(
          host(onRunFaster: () {}, onIntro: () {}, selected: key),
        );
        expect(find.byIcon(PhosphorIconsRegular.check), findsOneWidget, reason: key);
      }
    });

    testWidgets('"Return from injury" is still coming soon (out of scope)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(host(onRunFaster: () {}, onIntro: () {}));
      await tester.tap(find.text('Return from injury'));
      await tester.pump();
      expect(find.textContaining('coming soon'), findsOneWidget);
    });
  });

  testWidgets('Run faster: Continue stays disabled until a wheel is moved', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);

    final seenTitles = <String>{};
    void collectTitles() {
      for (final t in tester.widgetList<Text>(find.byType(Text))) {
        if (t.data != null) seenTitles.add(t.data!);
      }
    }

    await tester.tap(find.text('Run faster'));
    await _settle(tester);
    collectTitles();

    // No race picker: straight to experience.
    expect(find.text("What's your\nrunning experience?"), findsOneWidget);
    await tester.tap(find.text('Seasoned runner'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    await tester.tap(find.text('20–35 km/week'));
    await tester.pump();
    // weekly volume → runs per week → days → long-run day → current time
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Continue'));
      await _settle(tester);
      collectTitles();
    }

    expect(find.text('Your current\nbest time'), findsOneWidget);
    expect(find.text("I don't have a time"), findsNothing);
    // The placeholder time is on the wheels but is not an answer.
    expect(_continueEnabled(tester), isFalse);
    expect(
      find.text('Scroll the wheels to your time to continue.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('Your current\nbest time'), findsOneWidget);
    expect(_vdot(tester).provisional, isTrue);

    // Moving a wheel is a real entry.
    await tester.drag(find.byType(CupertinoPicker).at(1), const Offset(0, -88));
    await _settle(tester);
    expect(_continueEnabled(tester), isTrue);
    expect(_vdot(tester).provisional, isFalse);
    expect(
      find.text('Scroll the wheels to your time to continue.'),
      findsNothing,
    );

    // A different distance has no time yet: disabled again.
    await tester.tap(find.text('10K'));
    await _settle(tester);
    expect(_continueEnabled(tester), isFalse);
    // Back to the distance that has the entered time: enabled.
    await tester.tap(find.text('5K'));
    await _settle(tester);
    expect(_continueEnabled(tester), isTrue);
    final vdot = _vdot(tester).vdot;

    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('How long do you\nwant to train?'), findsOneWidget);
    for (final w in kRunFasterPlanWeeks) {
      expect(find.text('$w wk'), findsOneWidget);
    }
    await tester.tap(find.text('$kRunFasterRecommendedWeeks wk'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    collectTitles();

    // The reveal shows the paces the plan will use, from the entered time.
    expect(find.text('How we built your plan'), findsOneWidget);
    expect(find.text('Session paces'), findsOneWidget);
    final t = RunFasterTargets.forVdot(vdot);
    final tempoLo = t.tempo.minSecondsPerKm ~/ 5 * 5;
    expect(find.textContaining('Tempo ${tempoLo ~/ 60}:'), findsWidgets);
    expect(find.textContaining('Intervals'), findsWidgets);

    expect(seenTitles, isNot(contains('What race are\nyou running?')));
    expect(seenTitles, isNot(contains('What do you want\nfrom race day?')));
    for (final s in seenTitles) {
      expect(s.toLowerCase(), isNot(contains('race day')), reason: s);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Intro: only days and plan length are asked, then the reveal', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);

    final seenTitles = <String>{};
    void collectTitles() {
      for (final t in tester.widgetList<Text>(find.byType(Text))) {
        if (t.data != null) seenTitles.add(t.data!);
      }
    }

    await tester.tap(find.text('Intro to running'));
    await _settle(tester);
    collectTitles();

    // Straight to the day picker, three days pre-selected.
    expect(find.text('Which days\nwork for you?'), findsOneWidget);
    expect(_continueEnabled(tester), isTrue);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    collectTitles();

    expect(find.text('How long do you\nwant to train?'), findsOneWidget);
    for (final w in kIntroPlanWeeks) {
      expect(find.text('$w wk'), findsOneWidget);
    }
    expect(
      find.text(OpenGoal.intro.lengthVerdict(kIntroRecommendedWeeks)),
      findsOneWidget,
    );
    await tester.tap(find.text('$kIntroRecommendedWeeks wk'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    collectTitles();

    expect(find.text('How we built your plan'), findsOneWidget);
    expect(find.text('$kIntroRecommendedWeeks-week plan'), findsOneWidget);
    expect(find.text('Run 30 minutes'), findsOneWidget);
    // Time based: no volume tuning, no long-run or speed rows.
    expect(find.text('FINE-TUNE'), findsNothing);
    expect(find.text('Long run day'), findsNothing);
    expect(find.text('Speed workouts'), findsNothing);

    // Global floor kept in engine memory; provisional.
    expect(_vdot(tester), (vdot: 30, provisional: true));

    for (final skipped in [
      "What's your\nrunning experience?",
      'How much do you run\nin a typical week?',
      'Your current\nbest time',
      'Got a recent\nrun time?',
      "What's your\ncurrent race time?",
      'What race are\nyou running?',
    ]) {
      expect(seenTitles, isNot(contains(skipped)));
    }
    expect(tester.takeException(), isNull);
  });

  group('Intro reveal data', () {
    test('projection: walk/run weeks, no quality, no long run', () {
      final p = PlanProjection.build(_introAnswers(), now: _now);
      expect(p.weeks.length, 10);
      expect(p.maxQuality, 0);
      expect(p.maxLongRunKm, 0);
      final sessions = p.typicalWeek.where((d) => d.isTraining).toList();
      expect(sessions.map((d) => d.weekday).toList(), [0, 2, 4]);
      for (final d in sessions) {
        expect(d.templateId, kWalkRunTemplateId);
      }
      expect(p.peakWeeklyKm, greaterThan(p.minWeeklyKm));
    });

    test('receipt: read-only goal, editable days and length', () {
      final a = _introAnswers();
      final rows = buildReceiptRows(
        a,
        PlanProjection.build(a, now: _now),
        useMiles: false,
      );
      final byLabel = {for (final r in rows) r.label: r};
      expect(byLabel['Goal']!.value, 'Run 30 minutes');
      expect(byLabel['Goal']!.editTarget, isNull);
      expect(
        byLabel['Available days']!.editTarget,
        PlanEditTarget.trainingDays,
      );
      expect(byLabel['Plan length']!.editTarget, PlanEditTarget.planStart);
      expect(byLabel.containsKey('Long run day'), isFalse);
      expect(byLabel.containsKey('Speed workouts'), isFalse);
      expect(byLabel.containsKey('Runs per week'), isFalse);
    });
  });
}
