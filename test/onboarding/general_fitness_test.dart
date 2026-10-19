/// General fitness goal: no race, no race date, a chosen block length; mostly
/// easy running with a weekly long run and at most one controlled quality
/// session a week; no taper and no race day at the end.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/engines/config/archetype_envelope.dart';
import 'package:run_app/engines/config/archetype_table.dart'
    show ExperienceLevel;
import 'package:run_app/engines/config/workout_template_library.dart'
    show RaceDistance, WorkoutIntent;
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/engines/plan/plan_materialization_coordinator.dart';
import 'package:run_app/engines/plan/plan_materializer.dart';
import 'package:run_app/engines/planner/race_plan_builder.dart';
import 'package:run_app/engines/runtime/vdot_adaptation_guard.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:run_app/onboarding/plan_reveal_data.dart';
import 'package:run_app/onboarding/plan_reveal_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

final _now = DateTime(2026, 10, 19); // a Monday

OnboardingAnswers _answers({
  int weeks = 12,
  String experience = 'intermediate',
  List<int> days = const [0, 2, 4, 6],
  double baselineKm = 25,
}) => OnboardingAnswers(
  goal: 'fitness',
  raceDate: _now.add(Duration(days: weeks * 7)),
  experienceRaw: 'regular',
  experienceBridged: experience,
  baselineWeeklyKm: baselineKm,
  runsPerWeek: days.length,
  selectedDays: days,
  longRunDayIndex: days.last,
  paceDistance: '5k',
  paceDistanceKm: 5,
  currentTimeSec: 0,
  startDate: _now,
  planWeeks: weeks,
  vdot: 40,
  vdotProvisional: true,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('goal page', () {
    Widget host({VoidCallback? onFitness, String? selected}) => MaterialApp(
      home: Scaffold(
        body: OPageGoal(
          selected: selected,
          onOpenRaceFunnel: () {},
          onSelectFirstTimer: (_) {},
          onSelectGeneralFitness: onFitness,
        ),
      ),
    );

    testWidgets('"General fitness" is selectable — no "coming soon"', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var taps = 0;
      await tester.pumpWidget(host(onFitness: () => taps++));

      await tester.tap(find.text('General fitness').last);
      await tester.pump();

      expect(taps, 1);
      expect(find.textContaining('coming soon'), findsNothing);
    });

    testWidgets('"Run faster" is still coming soon', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(host(onFitness: () {}));

      await tester.tap(find.text('Run faster (general fitness)'));
      await tester.pump();

      expect(find.textContaining('coming soon'), findsOneWidget);
    });

    testWidgets('the row shows selected once fitness is the goal', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(host(onFitness: () {}, selected: 'fitness'));

      // Exactly one check: the General-fitness row ("Upcoming race" and the
      // first-timer rows stay unselected).
      expect(find.byIcon(PhosphorIconsRegular.check), findsOneWidget);
    });
  });

  testWidgets('funnel: General fitness skips race picker, race goal and target '
      'time and reaches the reveal', (tester) async {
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

    await tester.tap(find.text('General fitness').last);
    await _settle(tester);
    collectTitles();

    // Race picker skipped — straight to a race-free experience question.
    expect(find.text("What's your\nrunning experience?"), findsOneWidget);
    await tester.tap(find.text('Regular runner'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    expect(
      find.text('How much do you run\nin a typical week?'),
      findsOneWidget,
    );
    // 10K reference: the 0 km tier is offered (no half/marathon floor).
    expect(find.text('0 km/week'), findsOneWidget);
    await tester.tap(find.text('20–35 km/week'));
    await tester.pump();

    // weekly volume → runs per week → days → long-run day → current fitness
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Continue'));
      await _settle(tester);
      collectTitles();
    }

    expect(find.text('Got a recent\nrun time?'), findsOneWidget);
    expect(find.text('How long can you run\nwithout stopping?'), findsNothing);
    // No time entered → VDOT stays provisional.
    final v =
        (tester.state(find.byType(OnboardingScreen)) as dynamic).debugVdot
            as ({int vdot, bool provisional});
    expect(v.provisional, isTrue);

    await tester.tap(find.text('Continue'));
    await _settle(tester);

    expect(find.text('How long do you\nwant to train?'), findsOneWidget);
    expect(find.text('8 wk'), findsOneWidget);
    expect(find.text('12 wk'), findsOneWidget);
    expect(find.text('16 wk'), findsOneWidget);
    // Nothing chosen yet → Continue is inert.
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('How long do you\nwant to train?'), findsOneWidget);

    await tester.tap(find.text('12 wk'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    collectTitles();

    // The reveal.
    expect(find.text('How we built your plan'), findsOneWidget);
    expect(find.text('12-week plan'), findsOneWidget);
    expect(find.text('General fitness'), findsWidgets);

    // Never stopped on a race question.
    expect(seenTitles, isNot(contains('What race are\nyou running?')));
    expect(seenTitles, isNot(contains('What do you want\nfrom race day?')));
    for (final t in seenTitles) {
      expect(t.toLowerCase(), isNot(contains('race day')), reason: t);
      expect(t.toLowerCase(), isNot(contains('projected finish')), reason: t);
    }
    expect(tester.takeException(), isNull);
  });

  group('plan builder', () {
    for (final weeks in [8, 12, 16]) {
      test('$weeks weeks: no taper, requested length, 10K envelope, '
          'quality ≤ 1/week', () {
        final plan = RacePlanBuilder.build(
          currentWeeklyKm: 25,
          goalRace: 'fitness',
          raceDate: _now.add(Duration(days: weeks * 7)),
          experienceLevel: 'intermediate',
          now: _now,
          durationWeeks: weeks,
          runsPerWeek: 6,
        );

        expect(plan.weeks.length, weeks);
        expect(plan.goalRace, 'fitness');
        expect(
          plan.weeks.where((w) => w.phase == TrainingPhase.taper),
          isEmpty,
        );
        expect(plan.weeks.where((w) => w.phase == TrainingPhase.peak), isEmpty);
        expect(plan.weeks.every((w) => w.hasLongRun), isTrue);
        expect(plan.weeks.every((w) => w.qualityCount <= 1), isTrue);

        const env = RaceArchetypeEnvelope.tenK;
        final peak = plan.weeks
            .map((w) => w.targetKm)
            .reduce((a, b) => a > b ? a : b);
        expect(peak, lessThanOrEqualTo(env.peakKm.max));
        expect(
          plan.weeks.every((w) => w.longRunKm <= env.longRunMaxKm),
          isTrue,
        );
        // It still builds: the last non-cutback week is above week 1.
        final lastBuild = plan.weeks.lastWhere((w) => w.week % 4 != 0);
        expect(lastBuild.targetKm, greaterThan(plan.weeks.first.targetKm));
      });
    }

    test('materialised weeks carry at most one quality session and no '
        'VO2 / speed / race-pace work, even on 6 days', () {
      for (final exp in ['beginner', 'intermediate', 'advanced']) {
        final skeleton = RacePlanBuilder.build(
          currentWeeklyKm: 30,
          goalRace: 'fitness',
          raceDate: _now.add(const Duration(days: 16 * 7)),
          experienceLevel: exp,
          now: _now,
          durationWeeks: 16,
          runsPerWeek: 6,
        );
        final plan = const PlanMaterializer().materialize(
          skeleton: skeleton,
          trainingDayIndices: const [0, 1, 2, 3, 4, 5],
          longRunDayIndex: 5,
          raceDistance: PlanMaterializationCoordinator.raceDistanceFrom(
            'fitness',
          ),
          experienceLevel: PlanMaterializationCoordinator.experienceLevelFrom(
            exp,
          ),
          vdot: 42,
          inputsFingerprint: 'fitness-test',
        );
        for (final w in plan.weeks) {
          final quality = w.days.where(
            (d) =>
                d.slot == MaterializedSlot.quality1 ||
                d.slot == MaterializedSlot.quality2,
          );
          expect(quality.length, lessThanOrEqualTo(1), reason: '$exp w$w');
          for (final d in quality) {
            expect(d.intent, WorkoutIntent.threshold, reason: exp);
          }
          expect(
            w.days.where((d) => d.slot == MaterializedSlot.longRun).length,
            1,
            reason: '$exp week ${w.weekNumber}',
          );
        }
      }
    });

    test('maps to the 10K volume reference everywhere', () {
      expect(
        PlanMaterializationCoordinator.raceDistanceFrom('fitness'),
        RaceDistance.tenK,
      );
      expect(_answers().raceDistance, RaceDistance.tenK);
      expect(_answers().experienceLevel, ExperienceLevel.intermediate);
    });

    test('a racer 10K plan still tapers (untouched)', () {
      final plan = RacePlanBuilder.build(
        currentWeeklyKm: 25,
        goalRace: '10k',
        raceDate: _now.add(const Duration(days: 12 * 7)),
        experienceLevel: 'intermediate',
        now: _now,
        durationWeeks: 12,
        runsPerWeek: 4,
      );
      expect(plan.weeks.where((w) => w.phase == TrainingPhase.taper).length, 2);
    });

    test('the VDOT guard sees no taper at the end of a fitness plan', () {
      expect(
        VdotAdaptationGuard.taperWeeks(planWeeks: 12, goalRace: 'fitness'),
        0,
      );
      expect(VdotAdaptationGuard.taperWeeks(planWeeks: 12, goalRace: '10k'), 1);
    });
  });

  group('reveal', () {
    test('projection: no taper week and quality ≤ 1 on 6 days', () {
      final p = PlanProjection.build(
        _answers(days: const [0, 1, 2, 3, 4, 5]),
        now: _now,
      );
      expect(p.weeks.length, 12);
      expect(p.weeks.any((w) => w.phase == TrainingPhase.taper), isFalse);
      expect(p.maxQuality, lessThanOrEqualTo(1));
    });

    test('Goal row reads "General fitness" and is not editable', () {
      final rows = buildReceiptRows(_answers(), null, useMiles: false);
      final goal = rows.firstWhere((r) => r.label == 'Goal');
      expect(goal.value, 'General fitness');
      expect(goal.editTarget, isNull);
    });

    test('no race / finish-time wording anywhere on the receipt', () {
      final p = PlanProjection.build(_answers(), now: _now);
      final rows = buildReceiptRows(_answers(), p, useMiles: false);
      for (final r in rows) {
        final text = '${r.label} ${r.value}'.toLowerCase();
        for (final banned in ['race', 'finish', ' pr', 'projected']) {
          expect(text, isNot(contains(banned)), reason: text);
        }
      }
    });
  });

  testWidgets('welcome: no projected finish, no race projections', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OPageWelcome(
            firstName: 'Sam',
            goal: 'fitness',
            vdot: 40,
            planWeeks: 12,
            experienceLevel: 'intermediate',
            currentTimeSec: 1800,
            timeIsEstimate: true,
            paceDistanceKm: 5,
            runsPerWeek: 4,
            baselineWeeklyKm: 25,
            raceDate: null,
            isGeneralFitness: true,
            onContinue: () {},
          ),
        ),
      ),
    );

    expect(find.text('Build your\naerobic fitness'), findsOneWidget);
    expect(find.textContaining('fitness plan is locked in'), findsOneWidget);
    expect(find.text('PROJECTED FINISH'), findsNothing);
    expect(find.text('ALSO WITHIN REACH'), findsNothing);
    expect(find.text('12 weeks'), findsOneWidget);
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      final s = (t.data ?? '').toLowerCase();
      expect(s, isNot(contains('race')), reason: s);
      expect(s, isNot(contains('5k')), reason: s);
    }
  });
}
